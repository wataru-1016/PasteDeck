import AppKit
import PasteCore
import SwiftUI

extension ImageTool {
    var label: String {
        switch self {
        case .redaction: return "黒塗り"
        case .mosaic: return "モザイク"
        case .pen: return "ペン"
        case .highlighter: return "ハイライター"
        case .stamp: return "番号"
        case .arrow: return "矢印"
        case .rectangle: return "四角"
        case .ellipse: return "丸"
        case .text: return "テキスト"
        case .crop: return "トリミング"
        }
    }

    var symbolName: String {
        switch self {
        case .redaction: return "rectangle.fill"
        case .mosaic: return "square.grid.3x3.fill"
        case .pen: return "scribble"
        case .highlighter: return "highlighter"
        case .stamp: return "number.circle"
        case .arrow: return "arrow.up.right"
        // 黒塗り（rectangle.fill）と塗りの有無で描き分ける。同じ四角でも用途が違う
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .crop: return "crop"
        }
    }

    /// 使い方の一言。道具を選んだ直後に「どう操作するのか」を迷わせない
    var hint: String {
        switch self {
        case .redaction: return "隠したい場所をドラッグで囲みます"
        case .mosaic: return "囲んだ範囲を粗いマス目に置き換えます"
        case .pen: return "ドラッグでなぞって描きます"
        case .highlighter: return "ドラッグで半透明の線を引きます"
        case .stamp: return "画像を押して番号を置きます"
        case .arrow: return "始点から終点へドラッグします"
        case .rectangle: return "囲みたい範囲をドラッグします（枠だけを描きます）"
        case .ellipse: return "ドラッグした範囲に収まる丸を描きます"
        case .text: return "画像を押すと入力欄が出ます"
        case .crop: return "残したい範囲をドラッグで選びます"
        }
    }

    /// 道具を切り替える数字キー。`PanelController.tool(forKeyCode:)` と並びを合わせる
    var shortcutKey: String {
        guard let index = Self.allCases.firstIndex(of: self) else { return "" }
        return NumberKeyRules.toolKeyLabel(forIndex: index) ?? ""
    }
}

extension ImageSaveMode {
    var label: String {
        switch self {
        case .overwrite: return "上書き保存"
        case .addNew: return "新規保存"
        }
    }

    /// 押す前に取り違えないための補助説明。上書きは元の画像が戻せない
    var help: String {
        switch self {
        case .overwrite: return "元の画像を編集後の画像で置き換えます（⌘↩）"
        case .addNew: return "元の画像を残したまま、編集後の画像を履歴へ追加します（⇧⌘↩）"
        }
    }
}

extension StrokeWeight {
    /// 文字の大きさはピクセルで指定するため、この選択が出るのは線を引く道具だけ
    var label: String {
        switch self {
        case .thin: return "細"
        case .regular: return "中"
        case .bold: return "太"
        }
    }
}

/// ⌘E の画像編集画面。テキスト編集と同じくパネル内に重ねる
/// （別ウィンドウにするとパネルが key を失って閉じてしまう）。
///
/// キー操作は `PanelController.handleImageEditingKey(_:modifiers:)` が担当する
/// （⌘↩ で保存、⌘Z で取り消し、esc で中止、1〜9、0 で道具の切り替え）
struct ImageEditorOverlay: View {
    @ObservedObject var viewModel: PanelViewModel

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.55))
                .contentShape(Rectangle())
                // テキスト編集と違い、覆いを押しても閉じない。
                // 描き込みは打ち直しが利かず、誤って捨てる代償が大きい
                .onTapGesture {}

            editorCard
        }
    }

    private var editorCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            header
            if let error = viewModel.imageEditError {
                warning(error)
            }
            toolbar
            styleBar
            resizeBar
            canvas
            footer
        }
        .padding(16)
        // 広い画面では横にも大きく使う。上限を設けているのは、際限なく広げると
        // 縦長の画像で左右がただの余白になり、道具の並びだけが遠くなるため
        .frame(maxWidth: 1440)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .padding(20)
    }

    // MARK: - ヘッダー

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.badge.checkmark")
                .foregroundStyle(Color.accentColor)
            Text("画像を編集")
                .font(.system(size: 14, weight: .semibold))
            if let name = viewModel.editingImageItem?.sourceAppName {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let source = viewModel.editingImage {
                Text(currentSizeLabel(source))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func warning(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
        }
        .font(.caption)
        .foregroundStyle(.orange)
    }

    /// 切り抜きを反映した、書き出し後の大きさ
    private func currentSizeLabel(_ source: ImageEditSource) -> String {
        let rect = ImageEditRules.cropRect(in: viewModel.imageEdits, imageSize: source.size)
        let size = ImageEditRules.resizedSize(rect.integral.size, target: viewModel.imageResizeTarget)
        return ImageEditRules.sizeLabel(
            pixelWidth: Int(size.width),
            pixelHeight: Int(size.height)
        )
    }

    // MARK: - 道具

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolRow(showLabels: true)
            toolRow(showLabels: false)
        }
    }

    private func toolRow(showLabels: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(ImageTool.allCases, id: \.self) { tool in
                ToolChip(
                    tool: tool,
                    isSelected: viewModel.imageTool == tool,
                    showLabel: showLabels,
                    action: { viewModel.imageTool = tool }
                )
            }

            Spacer(minLength: 12)

            Button {
                viewModel.undoImageEdit()
            } label: {
                Label("取り消す", systemImage: "arrow.uturn.backward")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(viewModel.imageEdits.isEmpty ? Color.secondary : Color.primary)
            .disabled(viewModel.imageEdits.isEmpty)
            .help("直前の操作を取り消す（⌘Z）")
        }
    }

    /// 色と寸法の選択。高さは常に確保して、道具を変えてもキャンバスが上下に跳ねないようにする
    private var styleBar: some View {
        let tool = viewModel.imageTool
        return HStack(spacing: 10) {
            if tool.usesStyle {
                ForEach(tool == .highlighter ? Array(StrokeColor.choices.prefix(4)) : StrokeColor.choices) { choice in
                    ColorSwatch(
                        choice: choice,
                        isSelected: viewModel.imageColor == choice.color,
                        action: { viewModel.imageColor = choice.color }
                    )
                }

                Divider().frame(height: 16)

                if tool == .text {
                    // 文字は太さの三段階ではなくピクセルで指定する。
                    // 貼り付け先で並ぶ他の文字と大きさを揃えたいことが多く、
                    // 「中」では画像ごとに何ピクセルになるのかが分からない
                    TextSizeField(
                        size: viewModel.imageTextSize,
                        range: textSizeRange,
                        onChange: viewModel.setImageTextSize,
                        isEditing: $viewModel.isEditingImageTextSize
                    )
                } else {
                    Text("太さ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(StrokeWeight.allCases, id: \.self) { weight in
                        WeightChip(
                            title: weight.label,
                            isSelected: viewModel.imageWeight == weight,
                            action: { viewModel.imageWeight = weight }
                        )
                    }
                }
            }

            Spacer(minLength: 12)

            Text(tool.hint)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(height: 24)
    }

    /// 指定できる文字の大きさ。読み込みが終わるまでは上限が決まらないので動かせない
    private var textSizeRange: ClosedRange<Int> {
        let lower = Int(ImageEditRules.minFontSize)
        guard let source = viewModel.editingImage else { return lower...lower }
        return lower...Int(ImageEditRules.maxFontSize(forImageSize: source.size))
    }

    private var resizeBar: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack {
                Text("リサイズ").font(.caption)
                ForEach([100, 75, 50, 25], id: \.self) { percent in
                    Button("\(percent)%") { viewModel.setResizePercent(percent) }.controlSize(.small)
                }
                ResizeWidthField(width: Binding(
                    get: { Int(viewModel.imageOutputSize.width) },
                    set: { viewModel.imageResizeTarget = .width($0) }
                ), isEditing: $viewModel.isEditingImageWidth)
                Spacer()
                Picker("形式", selection: $viewModel.imageExportFormat) {
                    ForEach(viewModel.imageExportFormats, id: \.self) { format in Text(format.label).tag(format) }
                }
                .labelsHidden()
                .frame(width: 120)
                Button("形式変換コピー") { viewModel.copyExportedImage() }.disabled(viewModel.editingImage == nil)
            }
            Text(viewModel.imageExportFeedback ?? " ")
                .font(.caption)
                .lineLimit(1)
                .frame(height: 15, alignment: .trailing)
        }
    }

    // MARK: - キャンバス

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))

            if let source = viewModel.editingImage {
                ImageEditCanvas(
                    source: source,
                    edits: viewModel.imageEdits,
                    draft: viewModel.imageDraft,
                    textAnchor: viewModel.imageTextAnchor,
                    text: $viewModel.imageText,
                    textColor: viewModel.imageColor,
                    onDragChanged: viewModel.updateImageDraft,
                    onDragEnded: viewModel.commitImageDraft
                )
                .padding(8)
            } else if viewModel.imageEditError == nil {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - フッター

    private var footer: some View {
        HStack(spacing: 14) {
            Text("\(viewModel.imageEdits.count) 操作")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(keyHint)
                .font(.caption)
                .foregroundStyle(.tertiary)

            Button("取り消す") { viewModel.cancelEditing() }
            Button(ImageSaveMode.addNew.label) {
                viewModel.commitImageEditing(mode: .addNew)
            }
            .disabled(viewModel.editingImage == nil)
            .help(ImageSaveMode.addNew.help)
            Button(ImageSaveMode.overwrite.label) {
                viewModel.commitImageEditing(mode: .overwrite)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.editingImage == nil)
            .help(ImageSaveMode.overwrite.help)
        }
    }

    /// 何かを打っている間は ↩ と esc の意味が変わるため、案内も差し替える
    private var keyHint: String {
        if viewModel.isEditingImageWidth { return "↩ 幅を確定" }
        if viewModel.isEditingImageTextSize { return "↩ 大きさを確定" }
        return viewModel.isTypingImageText
            ? "↩ 文字を確定　esc 入力を取り消す"
            : "1〜9、0 道具　⌘Z 取り消し　⌘↩ 上書き保存　⇧⌘↩ 新規保存　esc 中止"
    }
}

/// 道具のボタン。上部バーのピン留めチップと意匠を揃える
private struct ToolChip: View {
    let tool: ImageTool
    let isSelected: Bool
    let showLabel: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: tool.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                if showLabel { Text(tool.label).font(.caption.weight(.medium)) }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
            )
            .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
        .help("\(tool.label)（\(tool.shortcutKey)）")
    }
}

private struct ResizeWidthField: View {
    @Binding var width: Int
    @Binding var isEditing: Bool
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 4) {
            Text("幅").font(.caption)
            TextField("幅", value: $width, format: .number)
                .frame(width: 65).focused($focused).onSubmit { focused = false }
            Text("px").font(.caption)
        }
        .onChange(of: focused) { _, value in isEditing = value }
        .onChange(of: isEditing) { _, value in if !value { focused = false } }
    }
}

/// 色の選択。白を選んでも見失わないよう、常に縁取りを付ける
private struct ColorSwatch: View {
    let choice: StrokeColorChoice
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(choice.color.swiftUIColor)
                .frame(width: 17, height: 17)
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                .padding(2.5)
                .overlay(
                    Circle().stroke(
                        isSelected ? Color.accentColor : Color.clear,
                        lineWidth: 2
                    )
                )
        }
        .buttonStyle(.plain)
        .help(choice.name)
    }
}

/// 文字の大きさをピクセルで指定する欄。
///
/// 数字を打っている間はキー操作の意味が変わる（1〜6 が道具の切り替えにならない、
/// esc で編集画面ごと閉じない）ため、入力中かどうかを外へ知らせる
private struct TextSizeField: View {
    /// ▲▼ 一回分の刻み。1px 刻みでは大きな画像で見た目が変わらず、押した手応えがない
    private static let step = 2

    let size: CGFloat
    let range: ClosedRange<Int>
    let onChange: (CGFloat) -> Void
    @Binding var isEditing: Bool

    @FocusState private var focused: Bool

    /// 保持は CGFloat だが、指定はピクセル単位なので整数で受け渡す
    private var pixels: Binding<Int> {
        Binding(
            get: { Int(size.rounded()) },
            set: { onChange(CGFloat($0)) }
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return HStack(spacing: 4) {
            Text("大きさ")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("", value: pixels, format: .number)
                .textFieldStyle(.plain)
                .font(.caption.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 34)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(shape.fill(Color.primary.opacity(0.06)))
                .overlay(shape.stroke(focused ? Color.accentColor : .clear, lineWidth: 1.5))
                .focused($focused)
                .onSubmit { focused = false }

            Text("px")
                .font(.caption)
                .foregroundStyle(.secondary)

            Stepper("", value: pixels, in: range, step: Self.step)
                .labelsHidden()
                .controlSize(.small)
        }
        .onChange(of: focused) { _, isFocused in isEditing = isFocused }
        // キー操作側（esc / ↩）からフォーカスを外させる。外れた時点で打った値が確定する
        .onChange(of: isEditing) { _, editing in
            if !editing { focused = false }
        }
    }
}

private struct WeightChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
                )
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
    }
}

/// 画像と描き込みを重ねて表示し、ドラッグを画像座標へ変換して伝える。
///
/// 縮小版の画像は 1 枚だけ持ち、トリミングは描く位置をずらして表現する。
/// 切り抜くたびに画像を作り直すより速く、切り抜きの取り消しも位置を戻すだけで済む
private struct ImageEditCanvas: View {
    /// 文字の入力欄の大きさ。キャンバスの端に寄せるときの折り返しにも使う
    private static let textFieldSize = CGSize(width: 240, height: 30)

    let source: ImageEditSource
    let edits: [ImageEdit]
    let draft: ImageEdit?
    let textAnchor: CGPoint?
    @Binding var text: String
    let textColor: StrokeColor
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: () -> Void

    @FocusState private var textFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            let cropRect = ImageEditRules.cropRect(in: edits, imageSize: source.size)
            let fit = ImageEditRules.fit(sourceSize: cropRect.size, in: geometry.size)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    draw(in: &context, fit: fit, cropRect: cropRect)
                }
                .contentShape(Rectangle())
                .gesture(
                    // minimumDistance を 0 にして、点を打つだけのペン操作も拾えるようにする
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            onDragChanged(ImageEditRules.imagePoint(
                                fromCanvas: value.location,
                                fit: fit,
                                cropRect: cropRect
                            ))
                        }
                        .onEnded { _ in onDragEnded() }
                )

                if let textAnchor {
                    textField(
                        at: ImageEditRules.canvasPoint(
                            fromImage: textAnchor,
                            fit: fit,
                            cropRect: cropRect
                        ),
                        in: geometry.size
                    )
                }
            }
        }
    }

    // MARK: - 文字の入力欄

    /// 押した位置に出す入力欄。キャンバスからはみ出す位置では内側へ寄せる
    private func textField(at point: CGPoint, in canvasSize: CGSize) -> some View {
        let size = Self.textFieldSize
        let x = min(max(point.x, 0), max(0, canvasSize.width - size.width))
        let y = min(max(point.y, 0), max(0, canvasSize.height - size.height))
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return TextField("文字を入力", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($textFocused)
            .padding(.horizontal, 9)
            .frame(width: size.width, height: size.height)
            .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(shape.stroke(textColor.swiftUIColor, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
            .offset(x: x, y: y)
            .onAppear { focusSoon() }
            // 入力欄を出したまま別の場所を押すと、同じビューが使い回されて
            // onAppear が再発火しない。位置の変化を見てフォーカスし直す
            .onChange(of: point) { focusSoon() }
    }

    private func focusSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            textFocused = true
        }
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

        for stroke in ImageEditRules.strokes(in: edits) {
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
        let lineWidth = stroke.lineWidth / fit.scale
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
                let width = lineWidth * (stroke.tool == .highlighter ? 3.5 : 1)
                let dot = CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)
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
                layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth * 3.5, lineCap: .butt, lineJoin: .round))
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
            let fontSize = stroke.fontSize / fit.scale
            let resolved = context.resolve(
                Text(body)
                    .font(ImageTextStyle.swiftUIFont(size: fontSize))
                    .foregroundStyle(color)
            )
            // 起点は文字の左上。保存側も同じ位置にベースラインを置く
            let measured = resolved.measure(in: CGSize(width: 10_000, height: 10_000))
            context.draw(resolved, in: CGRect(origin: toCanvas(anchor), size: measured))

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
