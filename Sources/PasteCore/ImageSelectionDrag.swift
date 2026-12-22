import CoreGraphics
import Foundation

/// 選択モードでのドラッグ 1 回分。座標は画像のピクセルで持つ。
///
/// 動かした形は持たず、いまの内容と、押した点からの移動量から毎回求める。
/// 1 つ前の形へ足していくと、端で抑えた分や丸めた分がたまり、ポインタと注釈がずれていく。
/// 画面の表示と、離したときの確定は、どちらも `applied` の結果を使う
public struct ImageSelectionDrag: Equatable, Sendable {
    /// 細い線や小さな文字でも押せるようにする、当たりの幅の下限（表示ポイント）
    public static let minHitDistance: CGFloat = 6
    /// つまみをつかめる半径（表示ポイント）
    public static let handleHitRadius: CGFloat = 9
    /// これより短い動きは、押しただけとみなす（表示ポイント）。
    /// 選ぶつもりのクリックで手が揺れても、位置がずれず、取り消しの手も増えないようにする
    static let minTravel: CGFloat = 3

    /// 押した先にあった注釈。nil なら何もないところを押した
    public let targetID: UUID?
    /// つまみを押したときの、そのつまみ。nil なら全体を動かす
    public let handle: ImageHandle?
    /// 押したまま、意図して動かしたか。一度動かしたら、元の位置の近くへ戻しても押しただけには戻さない
    public let hasMoved: Bool

    private let start: CGPoint
    private let location: CGPoint
    private let pixelsPerPoint: CGFloat

    /// 押した時点の状態を作る。選んでいる注釈のつまみを、重なっている別の注釈より優先する
    public init(
        at start: CGPoint,
        selectedID: UUID?,
        content: ImageEditContent,
        imageSize: CGSize,
        pixelsPerPoint: CGFloat,
        textSize: ImageTextMeasure
    ) {
        let selected = selectedID.flatMap(content.editableAnnotation)
        let grabbed = selected.flatMap {
            Self.handle(of: $0.stroke, near: start, within: Self.handleHitRadius * pixelsPerPoint, textSize: textSize)
        }
        let hit = grabbed == nil
            ? ImageEditRules.annotation(
                at: start,
                in: content,
                imageSize: imageSize,
                minDistance: Self.minHitDistance * pixelsPerPoint,
                textSize: textSize
            )
            : selected
        self.init(
            targetID: hit?.id, handle: grabbed, hasMoved: false,
            start: start, location: start, pixelsPerPoint: pixelsPerPoint
        )
    }

    /// つかんだところが決まっているときの、押した時点の状態（入力中の文字の欄で使う）
    public init(grabbing handle: ImageHandle?, of targetID: UUID, at start: CGPoint, pixelsPerPoint: CGFloat) {
        self.init(
            targetID: targetID, handle: handle, hasMoved: false,
            start: start, location: start, pixelsPerPoint: pixelsPerPoint
        )
    }

    private init(
        targetID: UUID?,
        handle: ImageHandle?,
        hasMoved: Bool,
        start: CGPoint,
        location: CGPoint,
        pixelsPerPoint: CGFloat
    ) {
        self.targetID = targetID
        self.handle = handle
        self.hasMoved = hasMoved
        self.start = start
        self.location = location
        self.pixelsPerPoint = pixelsPerPoint
    }

    /// ポインタを動かしたあとの状態
    public func moved(to location: CGPoint) -> ImageSelectionDrag {
        let travel = ImageEditRules.distance(start, location)
        return ImageSelectionDrag(
            targetID: targetID,
            handle: handle,
            hasMoved: hasMoved || travel >= Self.minTravel * pixelsPerPoint,
            start: start,
            location: location,
            pixelsPerPoint: pixelsPerPoint
        )
    }

    /// ドラッグした分を反映した内容。押しただけのとき、対象が無くなったときは nil
    public func applied(
        to content: ImageEditContent,
        imageSize: CGSize,
        textSize: ImageTextMeasure
    ) -> ImageEditContent? {
        guard let targetID, let stroke = content.editableAnnotation(targetID)?.stroke else { return nil }
        let bounds = ImageEditRules.cropRect(in: content, imageSize: imageSize)
        return applied(to: stroke, in: bounds, imageSize: imageSize, textSize: textSize)
            .flatMap { content.replacing(targetID, with: $0) }
    }

    /// ドラッグした分を反映した形。`stroke` には押した時点の形を渡す。押しただけのときは nil
    public func applied(
        to stroke: ImageStroke,
        in bounds: CGRect,
        imageSize: CGSize,
        textSize: ImageTextMeasure
    ) -> ImageStroke? {
        guard hasMoved else { return nil }
        let delta = CGVector(dx: location.x - start.x, dy: location.y - start.y)
        guard let handle else {
            return ImageEditRules.moved(stroke, by: delta, in: bounds, textSize: textSize)
        }
        // つまみの中心から外れたところを押しても、押した瞬間に形が跳ねないよう、移動量で動かす
        guard let origin = ImageEditRules.handles(of: stroke, textSize: textSize)
            .first(where: { $0.handle == handle })?.point
        else { return nil }
        return ImageEditRules.resized(
            stroke,
            dragging: handle,
            to: CGPoint(x: origin.x + delta.dx, y: origin.y + delta.dy),
            in: bounds,
            imageSize: imageSize,
            textSize: textSize
        )
    }

    /// 押した点に近いつまみ。小さな形ではつまみどうしが重なるので、いちばん近いものを選ぶ
    private static func handle(
        of stroke: ImageStroke,
        near point: CGPoint,
        within radius: CGFloat,
        textSize: ImageTextMeasure
    ) -> ImageHandle? {
        ImageEditRules.handles(of: stroke, textSize: textSize)
            .map { (handle: $0.handle, distance: ImageEditRules.distance($0.point, point)) }
            .filter { $0.distance <= radius }
            .min { $0.distance < $1.distance }?
            .handle
    }
}
