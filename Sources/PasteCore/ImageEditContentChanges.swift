import CoreGraphics
import Foundation

/// 文字が占める大きさ（画像ピクセル）を測る関数。
/// 測るには Core Text が要るため、PasteCore では持たずアプリの側から渡す
public typealias ImageTextMeasure = (_ text: String, _ fontSize: CGFloat) -> CGSize

/// 置いた注釈への変更（純粋関数のみ・テスト対象）。
///
/// どれも変えたあとの内容を返し、対象が無い・選べない・形が成り立たないときは nil を返す。
/// 隠す道具（黒塗り・モザイク）はここで弾き、画面の側の判定漏れで動かせてしまうのを防ぐ
extension ImageEditContent {
    /// 選んで直せる注釈。無ければ nil
    public func editableAnnotation(_ id: UUID) -> ImageAnnotation? {
        annotations.first { $0.id == id && $0.stroke.tool.isSelectable }
    }

    /// 注釈の形を置き換える。道具は変えられない
    public func replacing(_ id: UUID, with stroke: ImageStroke) -> ImageEditContent? {
        guard let target = editableAnnotation(id),
              stroke.tool == target.stroke.tool,
              ImageEditRules.isDrawable(stroke)
        else { return nil }
        return changing { $0.id == id ? stroke : nil }
    }

    /// 注釈を消す。番号なら、残りの番号を詰める
    public func removing(_ id: UUID) -> ImageEditContent? {
        guard editableAnnotation(id) != nil else { return nil }
        return replacingAnnotations(annotations.filter { $0.id != id })
    }

    /// 色を変える。番号はひと続きのものなので、置いてあるすべてに効かせる
    public func recoloring(_ id: UUID, to color: StrokeColor) -> ImageEditContent? {
        guard let target = editableAnnotation(id) else { return nil }
        return changing { sharesStyle($0, with: target) ? $0.stroke.with(color: color) : nil }
    }

    /// 線の太さ（番号なら印の大きさ）を変える。番号は、置いてあるすべてに効かせる
    public func reweighting(_ id: UUID, to weight: StrokeWeight, imageSize: CGSize) -> ImageEditContent? {
        guard let target = editableAnnotation(id) else { return nil }
        let lineWidth = ImageEditRules.lineWidth(forImageSize: imageSize, weight: weight)
        let bounds = ImageEditRules.cropRect(in: self, imageSize: imageSize)
        return changing { annotation in
            guard sharesStyle(annotation, with: target) else { return nil }
            guard annotation.stroke.tool == .stamp else { return annotation.stroke.with(lineWidth: lineWidth) }
            return ImageEditRules.resizedStamp(annotation.stroke, lineWidth: lineWidth, in: bounds)
        }
    }

    /// 開始番号を変え、置いてある番号をすべて振り直す
    public func numberingStamps(from start: Int) -> ImageEditContent {
        ImageEditContent(
            annotations: annotations,
            crop: crop,
            stampStart: ImageEditRules.clampedStampStart(start)
        ).renumbered()
    }

    /// 注釈の並びを差し替える。番号は並び順から振り直す
    func replacingAnnotations(_ annotations: [ImageAnnotation]) -> ImageEditContent {
        ImageEditContent(annotations: annotations, crop: crop, stampStart: stampStart).renumbered()
    }

    /// 番号を、置いた順に開始番号から振り直す。切り抜きの外にある番号も数に入れる
    private func renumbered() -> ImageEditContent {
        let order = annotations.filter { $0.stroke.tool == .stamp }.map(\.id)
        let numbers = Dictionary(uniqueKeysWithValues: zip(order, stampStart...))
        return changing { annotation in
            numbers[annotation.id].map { annotation.stroke.with(stampNumber: $0) }
        }
    }

    /// 注釈ごとに新しい形を求めて差し替える。nil を返した注釈はそのまま残す。識別子は変えない
    private func changing(_ transform: (ImageAnnotation) -> ImageStroke?) -> ImageEditContent {
        ImageEditContent(
            annotations: annotations.map { annotation in
                transform(annotation).map { ImageAnnotation(id: annotation.id, stroke: $0) } ?? annotation
            },
            crop: crop,
            stampStart: stampStart
        )
    }

    /// 色と大きさを一緒に変える注釈か。番号どうしは揃え、ほかは選んだ注釈だけを変える
    private func sharesStyle(_ annotation: ImageAnnotation, with target: ImageAnnotation) -> Bool {
        target.stroke.tool == .stamp ? annotation.stroke.tool == .stamp : annotation.id == target.id
    }
}

extension ImageEditRules {
    /// 番号の印の大きさを変える。範囲に収まっていた印は、大きくしても収まる位置へ寄せる
    /// （置いたときと同じ扱い）。切り抜く前に置いて外にある印は、中へ引き込まない
    static func resizedStamp(_ stroke: ImageStroke, lineWidth: CGFloat, in bounds: CGRect) -> ImageStroke {
        guard let center = stroke.points.first else { return stroke }
        let diameter = stampDiameter(lineWidth: lineWidth, in: bounds)
        let wasInside = bounds.contains(stampFrame(of: stroke, center: center))
        return stroke.with(
            points: [wasInside ? stampCenter(center, diameter: diameter, in: bounds) : center],
            lineWidth: lineWidth,
            stampDiameter: diameter
        )
    }

    static func stampFrame(of stroke: ImageStroke, center: CGPoint) -> CGRect {
        let diameter = stroke.stampDiameter ?? stampDiameter(lineWidth: stroke.lineWidth)
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }
}
