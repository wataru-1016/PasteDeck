import CoreGraphics

/// 折れ線と矩形の幾何。置いた注釈の当たり判定（`ImageSelectionRules`）だけが使う
enum ImageGeometry {
    static func boundingBox(of points: [CGPoint]) -> CGRect? {
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 折れ線を線分に分ける。点が 1 つだけなら、長さ 0 の線分として扱う
    static func segments(of line: [CGPoint]) -> [(CGPoint, CGPoint)] {
        guard line.count > 1 else { return line.map { ($0, $0) } }
        return Array(zip(line, line.dropFirst()))
    }

    static func distance(from point: CGPoint, to line: [CGPoint]) -> CGFloat {
        segments(of: line).map { distance(from: point, toSegment: $0.0, $0.1) }.min() ?? .infinity
    }

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let squared = dx * dx + dy * dy
        guard squared > 0 else { return ImageEditRules.distance(point, a) }
        let ratio = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / squared, 0), 1)
        return ImageEditRules.distance(point, CGPoint(x: a.x + dx * ratio, y: a.y + dy * ratio))
    }

    /// 矩形と線分の距離。触れていれば 0。
    /// 離れているときの最短は、必ず線分の端か矩形の角のどちらかで決まる
    static func distance(from rect: CGRect, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        guard !crosses(rect, from: a, to: b) else { return 0 }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
        ]
        let gaps = [ImageEditRules.distance(a, ImageEditRules.clamp(a, to: rect)), ImageEditRules.distance(b, ImageEditRules.clamp(b, to: rect))]
            + corners.map { distance(from: $0, toSegment: a, b) }
        return gaps.min() ?? .infinity
    }

    static func isInside(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count > 2 else { return false }
        let path = CGMutablePath()
        path.addLines(between: polygon)
        path.closeSubpath()
        return path.contains(point)
    }

    /// 線分が矩形に触れるか。線分のうち矩形に入る区間を、4 辺ごとに狭めて残るかを見る
    static func crosses(_ rect: CGRect, from a: CGPoint, to b: CGPoint) -> Bool {
        var entry: CGFloat = 0
        var exit: CGFloat = 1
        let sides: [(step: CGFloat, room: CGFloat)] = [
            (a.x - b.x, a.x - rect.minX), (b.x - a.x, rect.maxX - a.x),
            (a.y - b.y, a.y - rect.minY), (b.y - a.y, rect.maxY - a.y),
        ]
        for side in sides {
            if side.step == 0 {
                if side.room < 0 { return false }
            } else if side.step < 0 {
                entry = max(entry, side.room / side.step)
            } else {
                exit = min(exit, side.room / side.step)
            }
        }
        return entry <= exit
    }
}
