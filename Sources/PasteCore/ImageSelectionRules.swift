import CoreGraphics
import Foundation

/// 選んだ注釈の形を変えるつまみ
public enum ImageHandle: String, Equatable, CaseIterable, Sendable {
    /// 矢印の始点と終点
    case start, end
    /// 四角・丸・テキストの四隅
    case topLeft, topRight, bottomLeft, bottomRight

    /// ドラッグしている間、動かさずに残す側
    var opposite: ImageHandle {
        switch self {
        case .start: return .end
        case .end: return .start
        case .topLeft: return .bottomRight
        case .topRight: return .bottomLeft
        case .bottomLeft: return .topRight
        case .bottomRight: return .topLeft
        }
    }
}

/// つまみと、その位置（画像座標）
public struct ImageHandlePoint: Equatable, Sendable {
    public let handle: ImageHandle
    public let point: CGPoint
}

/// 置いた注釈の当たり判定と、移動・変形のルール（純粋関数のみ・テスト対象）。
/// 座標はすべて画像のピクセルで、切り抜いていても元画像を基準にする
extension ImageEditRules {
    /// つまみで縮められる最小の長さ（画像ピクセル）。`minStrokeSpan` ちょうどにすると、
    /// 座標の丸め誤差でわずかに下回り、誤クリック扱いで捨てられることがある
    private static let minResizedSpan = minStrokeSpan + 0.5
    /// 動かした注釈のうち、範囲に残す幅の、範囲の短辺に対する比率と下限（画像ピクセル）
    private static let visibleMarginRatio: CGFloat = 0.02
    private static let minVisibleMargin: CGFloat = 4
    /// 丸の輪郭を折れ線で近似するときの分割数。直径 4000px でもずれは 2px に満たない
    private static let ellipseSegments = 96
    /// 線が範囲から消える手前の位置を、二分して探す回数
    private static let visibleSearchSteps = 12

    // MARK: - 形

    /// 注釈を囲む矩形。選べない道具では nil
    public static func frame(of stroke: ImageStroke, textSize: ImageTextMeasure) -> CGRect? {
        guard stroke.tool.isSelectable, let first = stroke.points.first else { return nil }
        switch stroke.tool {
        case .rectangle, .ellipse:
            return stroke.rect
        case .stamp:
            return stampFrame(of: stroke, center: first)
        case .text:
            return CGRect(origin: first, size: textSize(stroke.text, stroke.fontSize))
        case .pen, .highlighter, .arrow:
            let margin = stroke.drawnLineWidth / 2
            return ImageGeometry.boundingBox(of: outline(of: stroke).flatMap { $0 })?.insetBy(dx: -margin, dy: -margin)
        case .redaction, .mosaic, .crop:
            return nil
        }
    }

    /// 選んだときに出すつまみ。形を変えられない道具では空
    public static func handles(of stroke: ImageStroke, textSize: ImageTextMeasure) -> [ImageHandlePoint] {
        switch stroke.tool {
        case .arrow:
            guard let endpoints = stroke.endpoints else { return [] }
            return [
                ImageHandlePoint(handle: .start, point: endpoints.from),
                ImageHandlePoint(handle: .end, point: endpoints.to),
            ]
        case .rectangle, .ellipse, .text:
            guard let frame = frame(of: stroke, textSize: textSize) else { return [] }
            return [
                ImageHandlePoint(handle: .topLeft, point: CGPoint(x: frame.minX, y: frame.minY)),
                ImageHandlePoint(handle: .topRight, point: CGPoint(x: frame.maxX, y: frame.minY)),
                ImageHandlePoint(handle: .bottomLeft, point: CGPoint(x: frame.minX, y: frame.maxY)),
                ImageHandlePoint(handle: .bottomRight, point: CGPoint(x: frame.maxX, y: frame.maxY)),
            ]
        case .pen, .highlighter, .stamp, .redaction, .mosaic, .crop:
            return []
        }
    }

    /// 線で描く道具の、線の通り道。文字と番号は面で当てるので空
    private static func outline(of stroke: ImageStroke) -> [[CGPoint]] {
        switch stroke.tool {
        case .pen, .highlighter:
            return [stroke.points]
        case .arrow:
            guard let endpoints = stroke.endpoints else { return [] }
            return [[endpoints.from, endpoints.to], arrowHead(of: stroke)]
        case .rectangle:
            guard let rect = stroke.rect else { return [] }
            return [[
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.minY),
            ]]
        case .ellipse:
            guard let rect = stroke.rect else { return [] }
            return [(0...ellipseSegments).map { index in
                let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(ellipseSegments)
                return CGPoint(
                    x: rect.midX + rect.width / 2 * cos(angle),
                    y: rect.midY + rect.height / 2 * sin(angle)
                )
            }]
        case .text, .stamp, .redaction, .mosaic, .crop:
            return []
        }
    }

    /// 矢印の頭を一周する点の並び
    private static func arrowHead(of stroke: ImageStroke) -> [CGPoint] {
        guard let endpoints = stroke.endpoints,
              let geometry = arrowGeometry(from: endpoints.from, to: endpoints.to, lineWidth: stroke.lineWidth)
        else { return [] }
        return [geometry.tip, geometry.left, geometry.right, geometry.tip]
    }

    // MARK: - 当たり判定

    /// その点にある注釈。重なっていれば、後から置いたもの（手前）を返す。
    ///
    /// 黒塗りとモザイクは選べないが、下にあるものも隠れて見えていないので、押した先には通さない。
    /// - Parameter minDistance: 細い線や小さな文字でも押せるようにする、当たりの幅の下限
    public static func annotation(
        at point: CGPoint,
        in content: ImageEditContent,
        imageSize: CGSize,
        minDistance: CGFloat,
        textSize: ImageTextMeasure
    ) -> ImageAnnotation? {
        let bounds = cropRect(in: content, imageSize: imageSize)
        guard bounds.contains(point) else { return nil }
        for annotation in content.annotations.reversed() {
            let stroke = annotation.stroke
            guard stroke.tool.isSelectable else {
                if stroke.rect?.contains(point) == true { return nil }
                continue
            }
            if isHit(stroke, at: point, minDistance: minDistance, textSize: textSize),
               isVisible(stroke, in: bounds, textSize: textSize) {
                return annotation
            }
        }
        return nil
    }

    static func isHit(
        _ stroke: ImageStroke,
        at point: CGPoint,
        minDistance: CGFloat,
        textSize: ImageTextMeasure
    ) -> Bool {
        guard stroke.tool.isSelectable, let first = stroke.points.first else { return false }
        switch stroke.tool {
        case .stamp:
            let radius = stampFrame(of: stroke, center: first).width / 2
            return distance(point, first) <= max(radius, minDistance)
        case .text:
            guard let frame = frame(of: stroke, textSize: textSize) else { return false }
            return frame
                .insetBy(dx: min(0, frame.width / 2 - minDistance), dy: min(0, frame.height / 2 - minDistance))
                .contains(point)
        default:
            let reach = max(stroke.drawnLineWidth / 2, minDistance)
            if outline(of: stroke).contains(where: { ImageGeometry.distance(from: point, to: $0) <= reach }) { return true }
            // 太い矢印の頭は、中ほどが軸からも縁からも離れるため、面でも当てる
            return ImageGeometry.isInside(point, polygon: arrowHead(of: stroke))
        }
    }

    /// 注釈の一部でも範囲の中に見えているか。
    /// 囲む矩形だけで決めると、斜めの矢印や、範囲を丸ごと囲む四角が「見えている」ことになる
    static func isVisible(_ stroke: ImageStroke, in bounds: CGRect, textSize: ImageTextMeasure) -> Bool {
        isTouching(stroke, bounds, reach: stroke.drawnLineWidth / 2, textSize: textSize)
    }

    /// 線の中心から `reach` までのどこかが範囲に触れているか。文字と番号は面で見る
    private static func isTouching(
        _ stroke: ImageStroke,
        _ bounds: CGRect,
        reach: CGFloat,
        textSize: ImageTextMeasure
    ) -> Bool {
        let lines = outline(of: stroke)
        guard !lines.isEmpty else {
            return frame(of: stroke, textSize: textSize)?.intersects(bounds) ?? false
        }
        return lines.contains { line in
            ImageGeometry.segments(of: line).contains { ImageGeometry.distance(from: bounds, toSegment: $0.0, $0.1) <= reach }
        }
    }

    // MARK: - 移動

    /// 注釈を動かす。一部が必ず範囲に残るよう、動かす量を抑える。
    /// 縦と横は別々に抑えるので、端に当たっても、端に沿っては動かせる
    public static func moved(
        _ stroke: ImageStroke,
        by delta: CGVector,
        in bounds: CGRect,
        textSize: ImageTextMeasure
    ) -> ImageStroke {
        guard let frame = frame(of: stroke, textSize: textSize) else { return stroke }
        let ranges = visibleShifts(of: frame, in: bounds)
        // 切り抜きの外へはみ出している線もある。今の位置より戻されることがないよう、0 は必ず許す
        let limited = CGVector(
            dx: min(max(delta.dx, min(ranges.x.lowerBound, 0)), max(ranges.x.upperBound, 0)),
            dy: min(max(delta.dy, min(ranges.y.lowerBound, 0)), max(ranges.y.upperBound, 0))
        )
        // 囲む矩形は残っていても、線そのものは外へ出ることがある。線の中心が範囲に入るところまで戻す
        func isInside(_ candidate: ImageStroke) -> Bool {
            isTouching(candidate, bounds, reach: 0, textSize: textSize)
        }
        let target = translated(stroke, by: limited)
        guard isInside(stroke), !isInside(target) else { return target }
        var shown: CGFloat = 0
        var hidden: CGFloat = 1
        for _ in 0..<visibleSearchSteps {
            let middle = (shown + hidden) / 2
            let candidate = translated(stroke, by: CGVector(dx: limited.dx * middle, dy: limited.dy * middle))
            if isInside(candidate) { shown = middle } else { hidden = middle }
        }
        return translated(stroke, by: CGVector(dx: limited.dx * shown, dy: limited.dy * shown))
    }

    /// 範囲から消えそうなら、一部が残る位置まで戻す。文字は、大きさや中身を変えると幅が縮む
    public static func keepingVisible(
        _ stroke: ImageStroke,
        in bounds: CGRect,
        textSize: ImageTextMeasure
    ) -> ImageStroke {
        guard let frame = frame(of: stroke, textSize: textSize) else { return stroke }
        let ranges = visibleShifts(of: frame, in: bounds)
        return translated(stroke, by: CGVector(
            dx: min(max(0, ranges.x.lowerBound), ranges.x.upperBound),
            dy: min(max(0, ranges.y.lowerBound), ranges.y.upperBound)
        ))
    }

    /// 囲む矩形の一部が範囲に残る、縦横それぞれの移動量
    private static func visibleShifts(
        of frame: CGRect,
        in bounds: CGRect
    ) -> (x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>) {
        let margin = max(min(bounds.width, bounds.height) * visibleMarginRatio, minVisibleMargin)
        let shifts = { (lower: CGFloat, upper: CGFloat, start: CGFloat, end: CGFloat) -> ClosedRange<CGFloat> in
            // 残す幅より小さい注釈は、丸ごと残す
            let kept = min(margin, upper - lower, end - start)
            let lowest = start + kept - upper
            return lowest...max(end - kept - lower, lowest)
        }
        return (
            shifts(frame.minX, frame.maxX, bounds.minX, bounds.maxX),
            shifts(frame.minY, frame.maxY, bounds.minY, bounds.maxY)
        )
    }

    private static func translated(_ stroke: ImageStroke, by delta: CGVector) -> ImageStroke {
        guard delta != .zero else { return stroke }
        return stroke.with(points: stroke.points.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) })
    }

    // MARK: - 変形

    /// つまみを `location` までドラッグしたときの形。反対側のつまみは動かさない。
    /// 誤クリック扱いになる小ささにはせず、最小の長さで止める
    public static func resized(
        _ stroke: ImageStroke,
        dragging handle: ImageHandle,
        to location: CGPoint,
        in bounds: CGRect,
        imageSize: CGSize,
        textSize: ImageTextMeasure
    ) -> ImageStroke {
        let points = handles(of: stroke, textSize: textSize)
        guard let grabbed = points.first(where: { $0.handle == handle })?.point,
              let fixed = points.first(where: { $0.handle == handle.opposite })?.point
        else { return stroke }

        if stroke.tool == .text {
            return resizedText(
                stroke, grabbed: grabbed, fixed: fixed, to: location,
                in: bounds, imageSize: imageSize, textSize: textSize
            )
        }
        // 描くときと同じく、範囲の外へは出さない。もともと外にあるつまみは、いまの位置まで許す
        let reachable = bounds.union(CGRect(origin: grabbed, size: .zero))
        let target = clamp(location, to: reachable)
        guard stroke.tool == .arrow else {
            return stroke.with(points: [fixed, CGPoint(
                x: spaced(target.x, from: fixed.x, toward: grabbed.x),
                y: spaced(target.y, from: fixed.y, toward: grabbed.y)
            )])
        }
        let tip = spaced(target, from: fixed, toward: grabbed)
        return stroke.with(points: handle == .start ? [tip, fixed] : [fixed, tip])
    }

    /// 文字は縦横の比を保って大きさだけを変える。ドラッグした先を対角線へ下ろした長さの比で決める
    private static func resizedText(
        _ stroke: ImageStroke,
        grabbed: CGPoint,
        fixed: CGPoint,
        to location: CGPoint,
        in bounds: CGRect,
        imageSize: CGSize,
        textSize: ImageTextMeasure
    ) -> ImageStroke {
        let diagonal = CGVector(dx: grabbed.x - fixed.x, dy: grabbed.y - fixed.y)
        let dragged = CGVector(dx: location.x - fixed.x, dy: location.y - fixed.y)
        let ratio = (dragged.dx * diagonal.dx + dragged.dy * diagonal.dy)
            / (diagonal.dx * diagonal.dx + diagonal.dy * diagonal.dy)
        let fontSize = clampedFontSize(stroke.fontSize * ratio, forImageSize: imageSize)
        guard fontSize != stroke.fontSize else { return stroke }

        // 幅は文字の大きさにぴったり比例しないので、変えた大きさで測り直して反対側を固定する
        let size = textSize(stroke.text, fontSize)
        let origin = CGPoint(
            x: diagonal.dx < 0 ? fixed.x - size.width : fixed.x,
            y: diagonal.dy < 0 ? fixed.y - size.height : fixed.y
        )
        return keepingVisible(stroke.with(points: [origin], fontSize: fontSize), in: bounds, textSize: textSize)
    }

    /// 反対側から最小の長さだけは離した座標。近づきすぎたら、もとの側へ戻す
    private static func spaced(_ value: CGFloat, from fixed: CGFloat, toward grabbed: CGFloat) -> CGFloat {
        guard abs(value - fixed) < minResizedSpan else { return value }
        return grabbed < fixed ? fixed - minResizedSpan : fixed + minResizedSpan
    }

    private static func spaced(_ point: CGPoint, from fixed: CGPoint, toward grabbed: CGPoint) -> CGPoint {
        let length = distance(fixed, grabbed)
        guard distance(point, fixed) < minResizedSpan, length > 0 else { return point }
        return CGPoint(
            x: fixed.x + (grabbed.x - fixed.x) / length * minResizedSpan,
            y: fixed.y + (grabbed.y - fixed.y) / length * minResizedSpan
        )
    }
}
