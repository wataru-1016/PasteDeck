import AppKit
import PasteCore
import SwiftUI

/// 画像と描き込みを重ねて表示し、ドラッグを画像座標へ変換して伝える。
///
/// 縮小版の画像は 1 枚だけ持ち、トリミングは描く位置をずらして表現する。
/// 切り抜くたびに画像を作り直すより速く、切り抜きの取り消しも位置を戻すだけで済む
struct ImageEditCanvas: View {
    private static let placeholder = "文字を入力"
    /// 入力欄の右端に空ける、文字の大きさに対する割合。次の 1 文字ぶんの余地を残し、
    /// 打つたびに欄が詰まって文字が欠けて見えないようにする
    private static let caretRoomRatio: CGFloat = 0.6
    /// 入力欄の横幅の下限（表示ポイント）。画像の右端近くを押しても打てるようにする
    private static let minTextFieldWidth: CGFloat = 40
    /// 入力欄とキー案内の間隔
    private static let keyHintGap: CGFloat = 6
    /// キー案内の高さの見積もり。下端に近いときに、案内を欄の上へ回す判定に使う
    private static let keyHintHeight: CGFloat = 22

    /// 画像の端にある注釈のつまみは、半分が画像の外に出る。それを描いてつかめるようにするための、
    /// まわりの余白。置く側がこの分を空けておく
    static let margin: CGFloat = 8

    let source: ImageEditSource
    let content: ImageEditContent
    let draft: ImageEdit?
    /// 選択枠とつまみを出す注釈。画面にだけ描き、保存する画像には渡さない
    let selection: ImageAnnotation?
    let textEntry: ImageTextEntry?
    @Binding var text: String
    let textColor: StrokeColor
    /// 書き込む文字の大きさ（画像ピクセル）。入力欄も確定後と同じ大きさで出す
    let textFontSize: CGFloat
    let onDragChanged: (ImageCanvasDrag) -> Void
    let onDragEnded: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let cropRect = ImageEditRules.cropRect(in: content, imageSize: source.size)
            let fit = ImageEditRules.fit(sourceSize: cropRect.size, in: geometry.size)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(in: &context, fit: fit, cropRect: cropRect)
                }
                .overlay { selectionLayer(fit: fit, cropRect: cropRect) }
                .contentShape(Rectangle().inset(by: -Self.margin))
                .gesture(dragGesture(fit: fit, cropRect: cropRect))

                if let textEntry {
                    textField(
                        at: ImageEditRules.canvasPoint(
                            fromImage: textEntry.origin,
                            fit: fit,
                            cropRect: cropRect
                        ),
                        scale: fit.scale,
                        in: geometry.size
                    )
                    .id(textEntry.id)
                }
            }
        }
    }

    /// 選択枠とつまみ。`Canvas` は自分の範囲の外を描かないので、余白まで広げた別の面に描く
    @ViewBuilder
    private func selectionLayer(fit: ImageEditRules.CanvasFit, cropRect: CGRect) -> some View {
        if let selection {
            Canvas { context, _ in
                context.translateBy(x: Self.margin, y: Self.margin)
                ImageSelectionOverlay(stroke: selection.stroke, fit: fit, cropRect: cropRect).draw(in: context)
            }
            .padding(-Self.margin)
            .allowsHitTesting(false)
        }
    }

    /// minimumDistance を 0 にして、点を打つだけのペン操作も拾えるようにする。
    /// 描く・選ぶの振り分けと、画像の外を押したときの扱いは `ImageEditorModel` が決める
    private func dragGesture(fit: ImageEditRules.CanvasFit, cropRect: CGRect) -> some Gesture {
        let toImage = { (point: CGPoint) in
            ImageEditRules.unclampedImagePoint(fromCanvas: point, fit: fit, cropRect: cropRect)
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                onDragChanged(ImageCanvasDrag(
                    canvasStart: value.startLocation,
                    start: toImage(value.startLocation),
                    location: toImage(value.location),
                    startsOnImage: fit.displayRect.contains(value.startLocation),
                    pixelsPerPoint: fit.scale,
                    time: value.time
                ))
            }
            .onEnded { _ in onDragEnded() }
    }

    // MARK: - 文字の入力欄

    /// 押した位置に出す入力欄。確定後と同じ書体・大きさ・色・行送りで、同じ位置に出す。
    /// 欄の大きさは打った文字に合わせ、右と下へ伸ばす
    private func textField(at point: CGPoint, scale: CGFloat, in canvasSize: CGSize) -> some View {
        let fontSize = max(textFontSize / scale, 1)
        let fieldSize = textFieldSize(at: point, fontSize: fontSize, in: canvasSize)
        // 欄の下に案内を置く余地が無いときは、欄の上へ回す
        let hintAbove = point.y + fieldSize.height + Self.keyHintGap + Self.keyHintHeight > canvasSize.height
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)

        let field = ImageTextInput(
            text: $text,
            placeholder: Self.placeholder,
            fontSize: fontSize,
            color: textColor
        )
        .frame(width: fieldSize.width, height: fieldSize.height)
        // 地は付けない（確定後と同じ見え方にする）。入力中であることは破線の枠で示す
        .overlay(
            shape.inset(by: -3)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .allowsHitTesting(false)
        )

        let hint = InlineKeyHint(items: [
            KeyHintItem(key: "↩", label: "確定"),
            KeyHintItem(key: "⇧↩", label: "改行"),
            KeyHintItem(key: "esc", label: "取り消す"),
        ])
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(.regularMaterial))

        // 案内は重ねるだけにして、欄の位置（＝確定後の文字の位置）を動かさない。
        // 案内の下にあるキャンバスも押せるよう、クリックは通す
        return field
            .overlay(alignment: hintAbove ? .topLeading : .bottomLeading) {
                hint
                    .fixedSize()
                    // 基準は案内の高さから直接求める。`$0[.top]` や `$0[.bottom]` で読むと、
                    // 先に書き換えた側の値が返り、ずらした分が打ち消されて案内が欄に被る
                    .alignmentGuide(.top) { $0.height + Self.keyHintGap }
                    .alignmentGuide(.bottom) { _ in -Self.keyHintGap }
                    // 右端に近いときは、はみ出す分だけ左へ寄せる
                    .alignmentGuide(.leading) { max(0, point.x + $0.width - canvasSize.width) }
                    .allowsHitTesting(false)
            }
            .offset(x: point.x, y: point.y)
    }

    /// 入力欄の大きさ。キャンバスの右端と下端で頭打ちにし、超えた分は欄の中で送る
    private func textFieldSize(at point: CGPoint, fontSize: CGFloat, in canvasSize: CGSize) -> CGSize {
        let content = ImageTextStyle.size(of: text.isEmpty ? Self.placeholder : text, fontSize: fontSize)
        let available = CGSize(
            width: max(canvasSize.width - point.x, Self.minTextFieldWidth),
            height: max(canvasSize.height - point.y, ImageEditRules.textLineHeight(fontSize: fontSize))
        )
        return CGSize(
            width: min(content.width + fontSize * Self.caretRoomRatio, available.width),
            height: min(content.height, available.height)
        )
    }

    // MARK: - 描画

    private func draw(
        in context: inout GraphicsContext,
        fit: ImageEditRules.CanvasFit,
        cropRect: CGRect
    ) {
        guard fit.displayRect.width > 0, fit.displayRect.height > 0 else { return }
        context.clip(to: Path(fit.displayRect))

        let imageRect = imageRect(fit: fit, cropRect: cropRect)
        context.draw(Image(nsImage: source.display), in: imageRect)

        for stroke in content.strokes {
            draw(stroke, in: &context, fit: fit, cropRect: cropRect, imageRect: imageRect)
        }

        switch draft {
        case .stroke(let stroke):
            draw(stroke, in: &context, fit: fit, cropRect: cropRect, imageRect: imageRect)
        case .crop(let rect):
            drawCropPreview(rect, in: &context, fit: fit, cropRect: cropRect)
        case nil:
            break
        }
    }

    /// 画像全体をキャンバスへ置く位置。
    /// 切り抜き範囲が表示領域に重なるよう、画像そのものをずらして描く
    private func imageRect(fit: ImageEditRules.CanvasFit, cropRect: CGRect) -> CGRect {
        let pointsPerPixel = 1 / fit.scale
        return CGRect(
            x: fit.displayRect.minX - cropRect.minX * pointsPerPixel,
            y: fit.displayRect.minY - cropRect.minY * pointsPerPixel,
            width: source.size.width * pointsPerPixel,
            height: source.size.height * pointsPerPixel
        )
    }

    /// 保存時（`ImageAnnotationRenderer`）と同じ形になるよう、頂点は画像座標で求めてから変換する。
    /// 表示座標のまま計算すると、縮小率によって矢印の頭の大きさがずれる
    private func draw(
        _ stroke: ImageStroke,
        in context: inout GraphicsContext,
        fit: ImageEditRules.CanvasFit,
        cropRect: CGRect,
        imageRect: CGRect
    ) {
        let color = stroke.color.swiftUIColor
        let lineWidth = stroke.drawnLineWidth / fit.scale
        let toCanvas = { (point: CGPoint) in
            ImageEditRules.canvasPoint(fromImage: point, fit: fit, cropRect: cropRect)
        }
        let toCanvasRect = { (rect: CGRect) in
            ImageEditRules.rect(
                from: toCanvas(CGPoint(x: rect.minX, y: rect.minY)),
                to: toCanvas(CGPoint(x: rect.maxX, y: rect.maxY))
            )
        }

        switch stroke.tool {
        case .pen, .highlighter:
            guard let first = stroke.points.first else { return }
            guard stroke.points.count > 1 else {
                let center = toCanvas(first)
                let dot = CGRect(
                    x: center.x - lineWidth / 2, y: center.y - lineWidth / 2,
                    width: lineWidth, height: lineWidth
                )
                var layer = context
                if stroke.tool == .highlighter { layer.blendMode = .multiply }
                layer.fill(Path(ellipseIn: dot), with: .color(color))
                return
            }
            var path = Path()
            path.addLines(stroke.points.map(toCanvas))
            if stroke.tool == .highlighter {
                var layer = context
                layer.blendMode = .multiply
                layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .round))
            } else {
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }

        case .stamp:
            guard let center = stroke.points.first, let number = stroke.stampNumber else { return }
            let point = toCanvas(center)
            let imageDiameter = stroke.stampDiameter ?? ImageEditRules.stampDiameter(lineWidth: stroke.lineWidth)
            let diameter = imageDiameter / fit.scale
            let rect = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2, width: diameter, height: diameter)
            context.fill(Path(ellipseIn: rect), with: .color(color))
            let text = Text(String(number)).font(ImageTextStyle.swiftUIFont(size: ImageEditRules.stampFontSize(diameter: imageDiameter, number: number) / fit.scale)).foregroundStyle(ImageEditRules.stampTextColor(for: stroke.color).swiftUIColor)
            context.draw(text, at: point, anchor: .center)

        case .redaction:
            guard let rect = stroke.rect else { return }
            context.fill(Path(toCanvasRect(rect)), with: .color(color))

        case .mosaic:
            guard let rect = stroke.rect else { return }
            // 粗くした画像を、元の画像と同じ位置に重ねて範囲だけ見せる
            context.drawLayer { layer in
                layer.clip(to: Path(toCanvasRect(rect)))
                layer.draw(Image(nsImage: source.mosaicDisplay), in: imageRect)
            }

        case .rectangle:
            guard let rect = stroke.rect else { return }
            // 角の丸めは保存側（CGContext の setLineJoin(.round)）に合わせる。
            // 既定の miter のままだと、太い枠で角の尖り方だけがプレビューと食い違う
            context.stroke(
                Path(toCanvasRect(rect)),
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
            )

        case .ellipse:
            guard let rect = stroke.rect else { return }
            context.stroke(
                Path(ellipseIn: toCanvasRect(rect)),
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth)
            )

        case .arrow:
            guard let endpoints = stroke.endpoints,
                  let geometry = ImageEditRules.arrowGeometry(
                      from: endpoints.from,
                      to: endpoints.to,
                      lineWidth: stroke.lineWidth
                  )
            else { return }
            var shaft = Path()
            shaft.move(to: toCanvas(endpoints.from))
            shaft.addLine(to: toCanvas(geometry.shaftEnd))
            context.stroke(
                shaft,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )

            var head = Path()
            head.move(to: toCanvas(geometry.tip))
            head.addLine(to: toCanvas(geometry.left))
            head.addLine(to: toCanvas(geometry.right))
            head.closeSubpath()
            context.fill(head, with: .color(color))

        case .text:
            guard let anchor = stroke.points.first else { return }
            let body = ImageEditRules.sanitizedText(stroke.text)
            guard !body.isEmpty else { return }
            // 起点は文字の左上。行送りとベースラインが保存側とずれないよう、同じ関数で描く
            context.withCGContext { cgContext in
                ImageTextStyle.draw(
                    body,
                    at: toCanvas(anchor),
                    fontSize: stroke.fontSize / fit.scale,
                    color: stroke.color,
                    in: cgContext
                )
            }

        case .crop:
            break
        }
    }

    /// 切り抜き範囲の外を暗くして、残る部分をそのまま見せる
    private func drawCropPreview(
        _ rect: CGRect,
        in context: inout GraphicsContext,
        fit: ImageEditRules.CanvasFit,
        cropRect: CGRect
    ) {
        let canvasRect = ImageEditRules.rect(
            from: ImageEditRules.canvasPoint(
                fromImage: CGPoint(x: rect.minX, y: rect.minY),
                fit: fit,
                cropRect: cropRect
            ),
            to: ImageEditRules.canvasPoint(
                fromImage: CGPoint(x: rect.maxX, y: rect.maxY),
                fit: fit,
                cropRect: cropRect
            )
        )

        var mask = Path(fit.displayRect)
        mask.addRect(canvasRect)
        context.fill(mask, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
        context.stroke(Path(canvasRect), with: .color(.white), lineWidth: 1)
    }
}
