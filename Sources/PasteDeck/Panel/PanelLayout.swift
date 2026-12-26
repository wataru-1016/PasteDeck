import AppKit
import PasteCore

/// 表示スタイルごとの窓の置き場所と、選択を動かすキーの割り当て。
/// どれも画面の情報を受け取って結果を返すだけの計算にしてある。
///
/// パレットの寸法の定数は標準（100%）の値。`scale` を受け取る計算は、設定の「パレットの大きさ」の
/// 倍率を掛けて返す。中身のほうは、ビューが同じ倍率（`paletteScale`）を掛けて描く
enum PanelLayout {
    /// コマンドパレットの基本の大きさ。左に 9 行（⌘1〜⌘9）と 1 段のキーヒントが収まり、
    /// 右のプレビューにも十分な幅が残る大きさにする
    static let paletteSize = CGSize(width: 840, height: 600)
    /// 画面の上端からパレットの上端までの距離（画面の高さに対する割合）。
    /// 真ん中より少し上に置き、視線を大きく動かさずに済むようにする
    static let paletteTopInsetRatio: CGFloat = 0.14
    /// 画面の端との間に必ず空ける余白。影が隣の画面へ写り込まないようにする
    static let screenMargin: CGFloat = 16
    /// 画像編集中の窓の大きさの下限。小さな画像でも、道具と設定が 1 行ずつ並び、
    /// 選びやすい広さのキャンバスが残るようにする。
    /// コマンドパレットの大きさも下回らず、⌘E を押したときに窓が縮まないようにする
    static func minImageEditingSize(scale: CGFloat) -> CGSize {
        CGSize(
            width: max(ImageEditorOverlay.minSingleRowWidth, paletteSize.width * scale),
            height: paletteSize.height * scale
        )
    }
    /// 画像編集中の窓の幅の上限。編集画面のカード（`ImageEditorOverlay` の
    /// 最大 1440pt）と、その周りの余白 20pt ずつが収まる幅にする。
    /// これより狭い画面では、画面の幅いっぱいまで使う
    /// （上段の道具と下段の設定・出力がそれぞれ 1 行に並ぶため、幅を割合で削ると窮屈になる）
    static let maxImageEditingWidth: CGFloat = 1480
    /// 画像編集中の窓の高さの上限。画面の高さに対する割合で決める。固定だと、広いディスプレイほど
    /// 大きな画像が画面の割に小さいままになる。低い画面では、割合に依らず `lowScreenImageEditingHeight`
    /// まで使う（画面の高さ自体が足りなければ、画面に収まるほうを採る）
    static let imageEditingHeightRatio: CGFloat = 0.88
    static let lowScreenImageEditingHeight: CGFloat = 720

    /// パレットの縦リストの行間と、リストの周りの余白
    static let paletteRowSpacing: CGFloat = 2
    static let paletteListPadding: CGFloat = 8

    /// コンパクトパレットの幅。上部 2 段目（種別チップと、右端のピン・シークレットモードのチップ（どちらも
    /// アイコンだけ））が収まる範囲で詰める。2 段目の中身は、実機のスクリーンショットで測ると
    /// 約 338pt。これに上部の左右の余白（`compactHeaderHorizontalPadding` × 2 = 24pt）を足した
    /// 362pt が窓に必要な幅で、2pt の余裕を持たせる。
    /// 窓がこれより狭いと、中身が窓の左右へはみ出して切れ、角丸が欠けて見える
    /// （360pt のときに左右 5pt ずつ切れていた）。シークレットモード中もチップはアイコンだけの
    /// ままにして、段が窓からはみ出さないようにする。
    /// シークレットモードの帯と複数選択の帯は、この幅では短い文に替える（`TemporaryModeBanner` /
    /// `SelectionStatusBar` の `isCompact`）
    static let compactPaletteWidth: CGFloat = 364
    /// コンパクトパレットの上部の左右の余白。通常のパレット（16pt）より詰める
    static let compactHeaderHorizontalPadding: CGFloat = 12
    /// コンパクトパレットで一度に見せる行の数
    static let compactListRowCount = 5
    /// コンパクトパレットの上部（検索欄と絞り込みの 2 段）の高さ。中身はおよそ 85pt
    /// （上の余白 14 + 検索欄の段 28 + 段の間 8 + チップの段 25 + 下の余白 10）。
    /// 窓の高さをこの値から計算するため、コンパクトでは上部をこの高さに固定する
    static let compactHeaderHeight: CGFloat = 88
    /// 区切り線の太さ
    static let paletteSeparatorThickness: CGFloat = 1
    /// ガラスの土台と、履歴と内容を載せる不透明の面との間に見せるガラスの幅
    static let paletteContentInset: CGFloat = 8
    /// カーソル位置を起点に開くとき、起点（入力位置やマウスポインタ）とパレットの間に空ける距離
    static let cursorAnchorGap: CGFloat = 6

    private static let leftArrowKeyCode: UInt16 = 123
    private static let rightArrowKeyCode: UInt16 = 124
    private static let downArrowKeyCode: UInt16 = 125
    private static let upArrowKeyCode: UInt16 = 126

    /// 設定の「パレットの大きさ」を、開く画面での倍率に直す
    static func paletteScale(for size: PaletteSize, in visibleFrame: NSRect) -> CGFloat {
        PaletteSizeRules.scale(
            for: size,
            paletteSize: paletteSize,
            visibleSize: visibleFrame.size,
            margin: screenMargin
        )
    }

    /// 開いたときのパレットの枠。マウスのある画面の `visibleFrame` の中だけに置き、
    /// 他の画面へはみ出さない
    static func paletteFrame(in visibleFrame: NSRect, scale: CGFloat) -> NSRect {
        let size = fittedPaletteSize(in: visibleFrame, scale: scale)
        let top = visibleFrame.maxY - visibleFrame.height * paletteTopInsetRatio
        let proposed = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: top - size.height,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// コンパクトパレットのリストの高さ。行の高さ・行間・余白から、`rows` 行ぶんを計算する
    static func paletteListHeight(rows: Int, scale: CGFloat) -> CGFloat {
        let count = CGFloat(max(rows, 1))
        let standardHeight = count * PaletteItemRow.rowHeight
            + (count - 1) * paletteRowSpacing
            + paletteListPadding * 2
        return standardHeight * scale
    }

    /// コンパクトパレットの窓の高さ（上部 + リスト 5 行ぶん + 区切り線か、ガラスの土台では面の下の余白）。
    /// シークレットモードや複数選択の帯が出ている間は、帯の分だけリストが縮む（窓は伸ばさない。
    /// 帯のたびに窓を伸縮させると、拡大プレビューや編集で広げて戻す動きと競合するため）
    static func compactPaletteHeight(scale: CGFloat) -> CGFloat {
        let edge = PanelStyle.compactPalette.usesGlassBase
            ? paletteContentInset * scale
            : paletteSeparatorThickness
        return compactHeaderHeight * scale
            + paletteListHeight(rows: compactListRowCount, scale: scale)
            + edge
    }

    /// 開いたときのコンパクトパレットの枠。上端は通常のコマンドパレットの枠とそろえる。
    /// 拡大プレビューやテキスト編集で通常の大きさへ広げても、上端が動かないようにするため
    static func compactPaletteFrame(in visibleFrame: NSRect, scale: CGFloat) -> NSRect {
        let size = compactPaletteSize(in: visibleFrame, scale: scale)
        let top = paletteFrame(in: visibleFrame, scale: scale).maxY
        let proposed = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: top - size.height,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// カーソル位置を起点にしたコンパクトパレットの枠
    static func compactPaletteFrame(
        anchoredTo anchor: NSRect,
        in visibleFrame: NSRect,
        scale: CGFloat
    ) -> NSRect {
        anchoredFrame(size: compactPaletteSize(in: visibleFrame, scale: scale), anchor: anchor, in: visibleFrame)
    }

    /// カーソル位置を起点にした通常のコマンドパレットの枠。大きいので画面の端では内側へ
    /// 押し戻されるが、中央に固定するより入力位置に近く、視線の移動が小さくて済む
    static func paletteFrame(
        anchoredTo anchor: NSRect,
        in visibleFrame: NSRect,
        scale: CGFloat
    ) -> NSRect {
        anchoredFrame(size: fittedPaletteSize(in: visibleFrame, scale: scale), anchor: anchor, in: visibleFrame)
    }

    /// `anchor`（入力位置（キャレットか入力欄の枠）の矩形か、大きさ 0 のマウスポインタの位置）を
    /// 起点にした枠。左端を起点にそろえてすぐ下に置き、下に収まらず上には収まるときだけ上に置く。
    /// 上下どちらにも収まらないときは、空きの広いほうへ置いたうえで画面の中へ押し戻す
    /// （このときは入力位置に重なる）
    private static func anchoredFrame(size: CGSize, anchor: NSRect, in visibleFrame: NSRect) -> NSRect {
        let available = visibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        let belowY = anchor.minY - cursorAnchorGap - size.height
        let aboveY = anchor.maxY + cursorAnchorGap
        let fitsBelow = belowY >= available.minY
        let fitsAbove = aboveY + size.height <= available.maxY
        let hasMoreRoomBelow = anchor.minY - available.minY >= available.maxY - anchor.maxY
        let placesBelow = fitsBelow || (!fitsAbove && hasMoreRoomBelow)
        let proposed = NSRect(
            x: anchor.minX,
            y: placesBelow ? belowY : aboveY,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// カーソル位置に開いたコンパクトパレットを、拡大プレビューとテキスト編集の間だけ広げる枠。
    /// 上端と左右の中心をコンパクトの枠にそろえ、画面からはみ出す分だけ内側へずらす
    static func paletteExpandedFrame(
        around compactFrame: NSRect,
        in visibleFrame: NSRect,
        scale: CGFloat
    ) -> NSRect {
        expandedFrame(size: fittedPaletteSize(in: visibleFrame, scale: scale), around: compactFrame, in: visibleFrame)
    }

    /// 画像編集中のパレットの枠。拡大プレビューと同じく、開いたときの枠から上端と左右の中心を保って広げる。
    /// 画面の中央へ動かすと、小さな画像では窓の大きさがほとんど変わらないまま位置だけが飛んで見える
    static func paletteEditingFrame(
        forImageSize imageSize: CGSize?,
        around baseFrame: NSRect,
        in visibleFrame: NSRect,
        scale: CGFloat
    ) -> NSRect {
        let size = imageEditingSize(forImageSize: imageSize, in: visibleFrame, margin: screenMargin, scale: scale)
        return expandedFrame(size: size, around: baseFrame, in: visibleFrame)
    }

    /// 画像編集中の窓の大きさ。大きな画像は上限の中で縮めて見せ、小さな画像では下限まで縮める。
    /// 開いたときの画像の大きさだけで決め、編集中のトリミングやリサイズでは変えない。
    /// `scale` は下限にだけ効く（編集画面の道具と設定は、パレットの大きさに合わせて拡大しない）
    static func imageEditingSize(
        forImageSize imageSize: CGSize?,
        in visibleFrame: NSRect,
        margin: CGFloat,
        scale: CGFloat
    ) -> CGSize {
        let available = visibleFrame.insetBy(dx: margin, dy: margin)
        let preferredHeight = max(visibleFrame.height * imageEditingHeightRatio, lowScreenImageEditingHeight)
        let maximum = CGSize(
            width: min(maxImageEditingWidth, available.width).rounded(.down),
            height: min(preferredHeight, available.height).rounded(.down)
        )
        return ImageEditWindowRules.windowSize(
            forImageSize: imageSize,
            chrome: ImageEditorOverlay.chrome(windowWidth: maximum.width),
            minimum: minImageEditingSize(scale: scale),
            maximum: maximum
        )
    }

    /// `baseFrame` の上端と左右の中心を保って広げた枠。画面からはみ出す分だけ内側へずらす
    private static func expandedFrame(size: CGSize, around baseFrame: NSRect, in visibleFrame: NSRect) -> NSRect {
        let proposed = NSRect(
            x: baseFrame.midX - size.width / 2,
            y: baseFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        return clamped(proposed, in: visibleFrame)
    }

    /// コンパクトパレットの窓の大きさ（画面に収まるよう縮めたもの）
    private static func compactPaletteSize(in visibleFrame: NSRect, scale: CGFloat) -> CGSize {
        let fitted = fittedSize(
            CGSize(width: compactPaletteWidth * scale, height: compactPaletteHeight(scale: scale)),
            in: visibleFrame
        )
        // 先に整数へそろえておく。`clamped` の丸めで高さだけが切り捨てられると、
        // 上端が通常の枠より 1pt 下がることがある
        return CGSize(width: fitted.width.rounded(.down), height: fitted.height.rounded(.down))
    }

    /// 選択を前後へ動かすキーなら移動量を返す。スタイルごとに並びの向きが違うため、
    /// 横に並ぶ下端バーは ← →、縦に並ぶパレット（通常・コンパクト）は ↑ ↓ だけを受け付ける。
    /// 受け付けないほうの矢印は検索欄のカーソル移動に使えるよう nil を返す
    static func selectionDelta(forKeyCode keyCode: UInt16, style: PanelStyle) -> Int? {
        let previousKeyCode = style.isVerticalList ? upArrowKeyCode : leftArrowKeyCode
        let nextKeyCode = style.isVerticalList ? downArrowKeyCode : rightArrowKeyCode
        switch keyCode {
        case previousKeyCode: return -1
        case nextKeyCode: return 1
        default: return nil
        }
    }

    /// コマンドパレットの窓の大きさ（画面に収まるよう縮めたもの）
    private static func fittedPaletteSize(in visibleFrame: NSRect, scale: CGFloat) -> CGSize {
        fittedSize(
            CGSize(width: paletteSize.width * scale, height: paletteSize.height * scale),
            in: visibleFrame
        )
    }

    /// 余白を除いた画面に収まる大きさへ縮める
    private static func fittedSize(_ size: CGSize, in visibleFrame: NSRect) -> CGSize {
        let available = visibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        return CGSize(
            width: max(min(size.width, available.width), 0),
            height: max(min(size.height, available.height), 0)
        )
    }

    /// 枠が余白を除いた画面からはみ出す分だけ内側へずらす
    private static func clamped(_ frame: NSRect, in visibleFrame: NSRect) -> NSRect {
        let available = visibleFrame.insetBy(dx: screenMargin, dy: screenMargin)
        let x = min(max(frame.minX, available.minX), available.maxX - frame.width)
        let y = min(max(frame.minY, available.minY), available.maxY - frame.height)
        // 端数のまま置くと文字がにじむため、位置は整数へ丸める。
        // 大きさは切り捨てて、丸めで余白の外へ 1pt 出ないようにする
        return NSRect(
            x: x.rounded(),
            y: y.rounded(),
            width: frame.width.rounded(.down),
            height: frame.height.rounded(.down)
        )
    }
}
