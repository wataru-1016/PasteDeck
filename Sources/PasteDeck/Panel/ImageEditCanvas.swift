import AppKit
import PasteCore
import SwiftUI

/// 画像と描き込みを重ねて表示し、ドラッグを画像座標へ変換して伝える。
///
/// 縮小版の画像は 1 枚だけ持ち、トリミングは描く位置をずらして表現する。
/// 切り抜くたびに画像を作り直すより速く、切り抜きの取り消しも位置を戻すだけで済む
struct ImageEditCanvas: View {
    /// 入力欄の横幅の下限（表示ポイント）。画像の右端近くを押しても打てるようにする
    private static let minTextFieldWidth: CGFloat = 40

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

            let field = textEntry.map { textFieldRect($0, fit: fit, cropRect: cropRect, in: geometry.size) }
            let area = activeArea(in: geometry.size)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(in: &context, fit: fit, cropRect: cropRect)
                }
                .overlay { selectionLayer(fit: fit, cropRect: cropRect) }
                .contentShape(Path(area))
                .gesture(dragGesture(fit: fit, cropRect: cropRect, field: field))

                if let textEntry, let field {
                    textField(in: field, scale: fit.scale)
                        .id(textEntry.id)
                    textEntryFrame(around: field, in: area)
                    keyHint(for: field, in: geometry.size)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            // 画像の外へ動かした入力欄が、上段と下段のボタンに被って見えたり、
            // ボタンへのクリックを奪ったりしないよう、見える範囲も押せる範囲もここまでにする
            .clipShape(Path(area))
            .contentShape(Path(area))
        }
    }

    /// 描いて押せる範囲。余白まで広げる。
    /// 入力欄は右端でも打てる幅を保つので、出している間は右だけその分も広げる（右にはボタンが無い）
    private func activeArea(in size: CGSize) -> CGRect {
        let trailing = textEntry == nil ? 0 : Self.minTextFieldWidth
        return CGRect(
            x: -Self.margin,
            y: -Self.margin,
            width: size.width + Self.margin * 2 + trailing,
            height: size.height + Self.margin * 2
        )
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
    private func dragGesture(fit: ImageEditRules.CanvasFit, cropRect: CGRect, field: CGRect?) -> some Gesture {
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
                    textEntryGrab: field.flatMap {
                        ImageEditRules.textEntryGrab(at: value.startLocation, field: $0)
                    },
                    pixelsPerPoint: fit.scale,
                    time: value.time
                ))
            }
            .onEnded { _ in onDragEnded() }
    }

    // MARK: - 文字の入力欄

    /// 押した位置に出す入力欄。確定後と同じ書体・大きさ・色・行送りで、同じ位置に出す。
    /// 地は付けない（確定後と同じ見え方にする）。入力中であることは破線の枠で示す
    private func textField(in field: CGRect, scale: CGFloat) -> some View {
        ImageTextInput(
            text: $text,
            placeholder: ImageTextEntryLayout.placeholder,
            fontSize: fontSize(scale: scale),
            color: textColor
        )
        .frame(width: field.width, height: field.height)
        .offset(x: field.minX, y: field.minY)
    }

    /// 入力欄のまわりの破線と、大きさを変えるつまみ。画面にだけ描き、保存する画像には渡さない
    private func textEntryFrame(around field: CGRect, in area: CGRect) -> some View {
        Canvas { context, _ in
            context.translateBy(x: -area.minX, y: -area.minY)
            context.stroke(
                Path(roundedRect: ImageEditRules.textEntryFrame(around: field), cornerRadius: 3, style: .continuous),
                with: .color(.accentColor),
                style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
            )
            for handle in ImageEditRules.textEntryHandles(around: field) {
                ImageSelectionOverlay.drawHandle(at: handle.point, in: context)
            }
        }
        .frame(width: area.width, height: area.height)
        .offset(x: area.minX, y: area.minY)
        // つかんだかどうかはキャンバスの側で判定する。ここで受けると、欄と一緒に
        // 座標の基準まで動き、ドラッグした量が正しく測れない
        .allowsHitTesting(false)
    }

    /// 入力中に使えるキーの案内。案内の下にあるキャンバスも押せるよう、クリックは通す
    private func keyHint(for field: CGRect, in canvasSize: CGSize) -> some View {
        let origin = { (size: ViewDimensions) in
            ImageEditRules.textEntryHintOrigin(
                hintSize: CGSize(width: size.width, height: size.height),
                field: field,
                canvasSize: canvasSize
            )
        }
        return Color.clear
            .frame(width: canvasSize.width, height: canvasSize.height)
            .overlay(alignment: .topLeading) {
                InlineKeyHint(items: [
                    KeyHintItem(key: "↩", label: "確定"),
                    KeyHintItem(key: "⇧↩", label: "改行"),
                    KeyHintItem(key: "esc", label: "取り消す"),
                ])
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(.regularMaterial))
                .fixedSize()
                .alignmentGuide(.leading) { -origin($0).x }
                .alignmentGuide(.top) { -origin($0).y }
            }
            .allowsHitTesting(false)
    }

    private func fontSize(scale: CGFloat) -> CGFloat {
        max(textFontSize / scale, 1)
    }

    /// 入力欄の位置と大きさ（表示ポイント）。大きさは打った文字に合わせて右と下へ伸ばし、
    /// キャンバスの右端と下端で頭打ちにする。超えた分は欄の中で送る
    private func textFieldRect(
        _ entry: ImageTextEntry,
        fit: ImageEditRules.CanvasFit,
        cropRect: CGRect,
        in canvasSize: CGSize
    ) -> CGRect {
        let origin = ImageEditRules.canvasPoint(fromImage: entry.origin, fit: fit, cropRect: cropRect)
        let fontSize = fontSize(scale: fit.scale)
        let content = ImageTextEntryLayout.fieldSize(of: text, fontSize: fontSize)
        let available = CGSize(
            width: max(canvasSize.width - origin.x, Self.minTextFieldWidth),
            height: max(canvasSize.height - origin.y, ImageEditRules.textLineHeight(fontSize: fontSize))
        )
        return CGRect(origin: origin, size: CGSize(
            width: min(content.width, available.width),
            height: min(content.height, available.height)
        ))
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
