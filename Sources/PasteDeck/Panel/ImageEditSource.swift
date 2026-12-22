import AppKit
import ImageIO
import PasteCore
import SwiftUI

/// ⌘E の画像編集で使う素材。
///
/// 保存用のフル解像度と、画面へ出す縮小版を分けて持つ。キャンバスはドラッグ中に
/// 毎フレーム描き直されるため、4K のスクリーンショットをそのまま描くと追従しない
struct ImageEditSource {
    /// 保存時に描き込みを適用する元画像
    let image: CGImage
    /// キャンバスへ出す縮小版
    let display: NSImage
    /// モザイク用に、縮小版の全体をあらかじめ粗くしたもの。
    /// 範囲ごとに作らず 1 枚で持つことで、塗り重ねてもマス目の位置がそろう
    let mosaicDisplay: NSImage
    /// ピクセル ÷ ポイント。Retina のスクリーンショットは 2。
    /// 保存時にこの比を戻さないと、貼り付け先で 2 倍の大きさになる
    let logicalScale: CGFloat

    var size: CGSize { CGSize(width: image.width, height: image.height) }
}

/// 履歴に保存された画像を編集できる形へ読み込む
enum ImageEditLoader {
    /// キャンバスへ出す縮小版の最大辺。Retina のパネル幅に対して等倍以上を確保する
    private static let displayMaxPixelSize = 2048

    static func load(flavors: [String: Data]) -> ImageEditSource? {
        guard let data = flavors[CaptureRules.pngType] ?? flavors["public.tiff"] else { return nil }

        // ピクセルは ImageIO から取る。NSImage 経由だと解像度を加味した論理サイズになり、
        // Retina のスクリーンショットが半分の大きさで書き出されてしまう
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              ImageEditRules.canEdit(pixelWidth: image.width, pixelHeight: image.height)
        else { return nil }

        guard let display = ImageDownsampler.cgImage(from: data, maxPixelSize: displayMaxPixelSize)
        else { return nil }

        let size = CGSize(width: image.width, height: image.height)
        // 縮小版のマス目は、縮んだぶんだけ小さくする。同じ大きさで作ると、
        // 画面では粗いのに保存すると細かい（またはその逆）という食い違いが出る
        let displayScale = CGFloat(display.width) / CGFloat(image.width)
        let block = ImageEditRules.mosaicBlockSize(forImageSize: size) * displayScale
        let mosaic = ImageBitmap.pixelated(display, block: block) ?? display

        return ImageEditSource(
            image: image,
            display: ImageDownsampler.nsImage(display),
            mosaicDisplay: ImageDownsampler.nsImage(mosaic),
            logicalScale: logicalScale(of: data, pixelWidth: image.width)
        )
    }

    /// 元データが持っている解像度（PNG の pHYs など）から、ピクセルとポイントの比を求める。
    /// 読めない場合は等倍として扱う
    private static func logicalScale(of data: Data, pixelWidth: Int) -> CGFloat {
        guard let nsImage = NSImage(data: data), nsImage.size.width > 0 else { return 1 }
        let scale = CGFloat(pixelWidth) / nsImage.size.width
        return scale > 0 ? scale : 1
    }
}

// MARK: - PasteCore の値を描画 API へ橋渡しする

extension StrokeColor {
    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// 書き込む文字の書体と描き方。
///
/// 確定後の画面（`ImageEditCanvas`）と保存（`ImageAnnotationRenderer`）は `draw` を共有し、
/// 入力欄（`ImageTextInput`）は同じ行送りとベースラインに揃える。
/// 書体・行送り・ベースラインの定義はここ 1 か所にまとめる
enum ImageTextStyle {
    /// タブの幅の、文字の大きさに対する比率。決めておかないと文字の大きさに依らない固定の幅になり、
    /// 縮小して見せる画面と実寸で保存する画像でずれる
    private static let tabWidthRatio: CGFloat = 2

    static func swiftUIFont(size: CGFloat) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func font(size: CGFloat) -> NSFont {
        .systemFont(ofSize: size, weight: .semibold)
    }

    /// Core Text へ直接渡す属性。`NSAttributedString.Key.foregroundColor` は
    /// AppKit 側の鍵なので、`CTLineDraw` に確実に効く CT の鍵を使う
    static func coreTextAttributes(size: CGFloat, color: StrokeColor) -> [NSAttributedString.Key: Any] {
        [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
    }

    static func paragraphStyle(fontSize: CGFloat) -> NSParagraphStyle {
        let lineHeight = ImageEditRules.textLineHeight(fontSize: fontSize)
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.tabStops = []
        style.defaultTabInterval = fontSize * tabWidthRatio
        return style
    }

    /// 行の上端からベースラインまで。文字が行の高さの中央に来るように決める。
    /// 行ごとに測らないのは、絵文字の混じった行だけがわずかに上下するのを防ぐため
    static func baselineOffset(fontSize: CGFloat) -> CGFloat {
        let font = font(size: fontSize)
        // descender は下向きが負
        return (ImageEditRules.textLineHeight(fontSize: fontSize) + font.ascender + font.descender) / 2
    }

    /// 文字を 1 行ずつ描く。`origin` は 1 行目の左上で、`context` は左上を原点にしておく
    static func draw(
        _ text: String,
        at origin: CGPoint,
        fontSize: CGFloat,
        color: StrokeColor,
        in context: CGContext
    ) {
        let lineHeight = ImageEditRules.textLineHeight(fontSize: fontSize)
        let baseline = baselineOffset(fontSize: fontSize)
        for (index, line) in ImageEditRules.textLines(text).enumerated() where !line.isEmpty {
            // 左上原点のまま描くと文字が裏返るため、行を置く位置で座標系を起こし直す
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y + lineHeight * CGFloat(index) + baseline)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = .zero
            CTLineDraw(coreTextLine(line, fontSize: fontSize, color: color), context)
            context.restoreGState()
        }
    }

    /// 文字が占める大きさ。幅はいちばん長い行、高さは行数ぶん
    static func size(of text: String, fontSize: CGFloat) -> CGSize {
        let lines = ImageEditRules.textLines(text)
        let width = lines
            .map { CTLineGetTypographicBounds(coreTextLine($0, fontSize: fontSize, color: .black), nil, nil, nil) }
            .max() ?? 0
        return CGSize(
            width: CGFloat(width),
            height: ImageEditRules.textLineHeight(fontSize: fontSize) * CGFloat(lines.count)
        )
    }

    private static func coreTextLine(_ line: String, fontSize: CGFloat, color: StrokeColor) -> CTLine {
        let attributes = coreTextAttributes(size: fontSize, color: color)
            .merging([.paragraphStyle: paragraphStyle(fontSize: fontSize)]) { current, _ in current }
        return CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes))
    }
}
