import CoreGraphics
import Foundation

/// 入力中の文字の欄の、つかんだところ
public enum ImageTextEntryGrab: Equatable, Sendable {
    /// 枠。欄ごと動かす
    case frame
    /// 四隅のつまみ。文字の大きさを変える
    case corner(ImageHandle)

    /// つまみをつかんだときの、そのつまみ
    public var handle: ImageHandle? {
        guard case .corner(let handle) = self else { return nil }
        return handle
    }
}

/// 入力中の文字の欄（枠・つまみ・キーの案内）のルール（純粋関数のみ・テスト対象）。
///
/// 欄の `field` は表示ポイントで渡す。枠とつまみの大きさや当たりは、画像の縮小率に関わらず
/// 画面の上で同じにする。文字の位置と大きさは、置いた文字と同じ規則（`moved` / `resized`）で決める
extension ImageEditRules {
    /// 欄と枠の間隔。文字の端に枠が重ならないようにする
    private static let textEntryFrameGap: CGFloat = 3
    /// 欄とキーの案内の間隔。四隅のつまみに案内が重ならないだけ離す
    private static let textEntryHintGap: CGFloat = 12
    /// 文字サイズを ▲▼ とキー（⌘+ / ⌘-）で変えるときの 1 回分の刻み（画像ピクセル）。
    /// 1px 刻みでは大きな画像で見た目が変わらず、押した手応えがない
    public static let fontSizeStep: CGFloat = 2

    /// 欄のまわりに出す枠
    public static func textEntryFrame(around field: CGRect) -> CGRect {
        field.insetBy(dx: -textEntryFrameGap, dy: -textEntryFrameGap)
    }

    /// 枠の四隅のつまみ
    public static func textEntryHandles(around field: CGRect) -> [ImageHandlePoint] {
        let frame = textEntryFrame(around: field)
        return [
            ImageHandlePoint(handle: .topLeft, point: CGPoint(x: frame.minX, y: frame.minY)),
            ImageHandlePoint(handle: .topRight, point: CGPoint(x: frame.maxX, y: frame.minY)),
            ImageHandlePoint(handle: .bottomLeft, point: CGPoint(x: frame.minX, y: frame.maxY)),
            ImageHandlePoint(handle: .bottomRight, point: CGPoint(x: frame.maxX, y: frame.maxY)),
        ]
    }

    /// その点でつかめるところ。欄の中は文字のカーソルを動かす場所なので、つかめない。
    /// 枠は細いので、外側に幅を持たせて当てる
    public static func textEntryGrab(at point: CGPoint, field: CGRect) -> ImageTextEntryGrab? {
        guard !field.contains(point) else { return nil }
        let frame = textEntryFrame(around: field)
        // 小さな欄でも、つまみどうしの間に枠をつかめる場所を残す
        let radius = min(ImageSelectionDrag.handleHitRadius, min(frame.width, frame.height) / 3)
        let nearest = textEntryHandles(around: field)
            .map { (handle: $0.handle, distance: distance($0.point, point)) }
            .min { $0.distance < $1.distance }
        if let nearest, nearest.distance <= radius { return .corner(nearest.handle) }

        let reach = ImageSelectionDrag.minHitDistance
        return frame.insetBy(dx: -reach, dy: -reach).contains(point) ? .frame : nil
    }

    /// キーの案内を置く位置（左上）。欄の下、入らなければ欄の上に置き、必ずキャンバスに収める。
    /// 欄がキャンバスの高さを使い切っていて上下とも空いていないときだけ、欄の下端に重ねる
    public static func textEntryHintOrigin(hintSize: CGSize, field: CGRect, canvasSize: CGSize) -> CGPoint {
        let below = field.maxY + textEntryHintGap
        let above = field.minY - textEntryHintGap - hintSize.height
        let lowest = canvasSize.height - hintSize.height
        let y: CGFloat
        if below <= lowest {
            y = max(below, 0)
        } else if above >= 0 {
            y = min(above, lowest)
        } else {
            y = lowest
        }
        return CGPoint(x: max(0, min(field.minX, canvasSize.width - hintSize.width)), y: y)
    }

    /// ⌘ と一緒に打たれた文字から、文字サイズの増減を決める。どちらでもなければ nil。
    ///
    /// キーの位置は配列で変わるので、打たれた文字で見る。`=` は US 配列で `+` と同じキーにあるので、
    /// ⇧ を押さなくても大きくする。JIS 配列では ⇧⌘- が `=` になるため、⇧ と一緒のときは受けない
    public static func fontSizeStep(forKeyCharacters characters: [String], isShifted: Bool) -> CGFloat? {
        if characters.contains("+") { return fontSizeStep }
        guard !isShifted else { return nil }
        if characters.contains("=") { return fontSizeStep }
        return characters.contains("-") ? -fontSizeStep : nil
    }
}
