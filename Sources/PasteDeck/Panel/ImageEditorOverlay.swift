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
        case .pen: return "pencil.tip"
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

    /// ボタンのツールチップ。アイコンだけのボタンなので、名前とキーと使い方をここで補う
    var helpText: String {
        "\(label)（\(shortcutKey)）\n\(hint)"
    }
}

extension ImageToolGroup {
    /// 読み上げで道具のまとまりを伝える名前
    var label: String {
        switch self {
        case .conceal: return "隠す"
        case .draw: return "描く"
        case .shape: return "図形と文字"
        case .crop: return "切り抜き"
        }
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
    /// 線を引く道具での呼び名
    var label: String {
        switch self {
        case .thin: return "細"
        case .regular: return "中"
        case .bold: return "太"
        }
    }

    /// 番号での呼び名。番号では線ではなく印の大きさが変わる
    var stampLabel: String {
        switch self {
        case .thin: return "小"
        case .regular: return "中"
        case .bold: return "大"
        }
    }
}

/// ⌘E の画像編集画面。テキスト編集と同じくパネル内に重ねる
/// （別ウィンドウにするとパネルが key を失って閉じてしまう）。
///
/// macOS のマークアップに倣い、上段に「キャンセル・道具・保存」、下段に「選んだ道具の設定・出力」を
/// 置き、間はすべて画像に使う。
/// キー操作は `PanelController.handleImageEditingKey(_:modifiers:)` が担当する
/// （⌘↩ で保存、⌘Z で取り消し、esc で中止、1〜9、0 で道具の切り替え）
struct ImageEditorOverlay: View {
    private enum Metrics {
        static let cardCornerRadius: CGFloat = 16
        static let cardPadding: CGFloat = 14
        static let sectionSpacing: CGFloat = 12
        /// 広い画面では横にも大きく使う。上限を設けているのは、際限なく広げると
        /// 縦長の画像で左右がただの余白になり、道具の並びだけが遠くなるため
        static let maxCardWidth: CGFloat = 1440
        /// 下段 1 行の高さ。道具を切り替えても変えず、キャンバスを上下に動かさない
        static let settingsRowHeight: CGFloat = 28
        static let settingsRowSpacing: CGFloat = 8
        /// 下段左（道具の設定）の幅の下限。最も幅を取るテキストの道具に合わせて確保し、
        /// 道具によって下段が 1 行と 2 行の間で切り替わらないようにする
        static let settingsMinWidth: CGFloat = 520
        static let toolNameWidth: CGFloat = 112
        /// リサイズ欄と寸法のボタンの間隔
        static let resizePanelGap: CGFloat = 8
    }

    @ObservedObject var viewModel: PanelViewModel

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.55))
                .contentShape(Rectangle())
                // テキスト編集と違い、覆いを押しても閉じない。
                // 描き込みは打ち直しが利かず、誤って捨てる代償が大きい
                .onTapGesture { viewModel.closeResizePanel() }

            editorCard
        }
        .overlayPreferenceValue(ResizeButtonAnchorKey.self) { anchor in
            resizePanelLayer(anchor: anchor)
        }
    }

    private var editorCard: some View {
        VStack(spacing: Metrics.sectionSpacing) {
            topBar
            canvas
            bottomBar
        }
        .padding(Metrics.cardPadding)
        .frame(maxWidth: Metrics.maxCardWidth)
        .modifier(ImageEditorCardBackground(cornerRadius: Metrics.cardCornerRadius))
        .padding(20)
    }

    // MARK: - 上段（キャンセル・道具・保存）

    private var topBar: some View {
        HStack(spacing: 12) {
            Button("キャンセル") { viewModel.cancelEditing() }
                .help("編集を破棄して閉じます（esc）")
                .frame(maxWidth: .infinity, alignment: .leading)

            toolStrip
                .fixedSize()

            HStack(spacing: 8) {
                Button(ImageSaveMode.addNew.label) {
                    viewModel.commitImageEditing(mode: .addNew)
                }
                .help(ImageSaveMode.addNew.help)

                Button(ImageSaveMode.overwrite.label) {
                    viewModel.commitImageEditing(mode: .overwrite)
                }
                .buttonStyle(.borderedProminent)
                .help(ImageSaveMode.overwrite.help)
            }
            .disabled(viewModel.editingImage == nil)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 道具の並び。用途のまとまりごとに区切り、右端に「元に戻す」を置く
    private var toolStrip: some View {
        HStack(spacing: 2) {
            ForEach(ImageToolGroup.allCases, id: \.self) { group in
                if group != ImageToolGroup.allCases.first { stripDivider }
                HStack(spacing: 2) {
                    ForEach(group.tools, id: \.self) { tool in
                        ImageToolButton(tool: tool, isSelected: viewModel.imageTool == tool) {
                            viewModel.imageTool = tool
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(group.label)
            }
            stripDivider
            ImageUndoButton(isEnabled: !viewModel.imageEdits.isEmpty) {
                viewModel.undoImageEdit()
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private var stripDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.15))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 5)
    }

    // MARK: - キャンバス

    private var canvas: some View {
        ZStack {
            // 画像の下は不透明の地にする。透過のある画像でも、背後のガラスや素材が透けない
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor))

            if let source = viewModel.editingImage {
                ImageEditCanvas(
                    source: source,
                    edits: viewModel.imageEdits,
                    draft: viewModel.imageDraft,
                    textAnchor: viewModel.imageTextAnchor,
                    text: $viewModel.imageText,
                    textColor: viewModel.imageColor,
                    textFontSize: viewModel.imageTextSize,
                    startsOnImageOnly: viewModel.imageTool.startsOnImageOnly,
                    onDragChanged: viewModel.updateImageDraft,
                    onDragEnded: viewModel.commitImageDraft
                )
                .padding(8)
            } else if let error = viewModel.imageEditError {
                warning(error)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 知らせは画像の上に重ね、出入りでキャンバスの大きさを変えない。
        // 重なった部分からも描き始められるよう、クリックは下のキャンバスへ通す
        .overlay(alignment: .top) {
            if viewModel.editingImage != nil, let error = viewModel.imageEditError {
                warning(error)
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let feedback = viewModel.imageExportFeedback {
                toast(feedback, systemImage: "checkmark.circle.fill", tint: .green)
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }

    private func warning(_ message: String) -> some View {
        toast(message, systemImage: "exclamationmark.triangle.fill", tint: .orange)
    }

    private func toast(_ message: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(tint)
            Text(message).foregroundStyle(.primary)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
    }

    // MARK: - 下段（道具の設定・出力）

    /// 幅が足りないときは、設定と出力を 2 行に分ける。
    /// 設定の幅は道具に依らず確保しているので、どちらになるかは道具を切り替えても変わらない
    private var bottomBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                toolSettings
                Spacer(minLength: 0)
                outputControls
            }
            .frame(height: Metrics.settingsRowHeight)

            VStack(alignment: .leading, spacing: Metrics.settingsRowSpacing) {
                toolSettings
                    .frame(height: Metrics.settingsRowHeight)
                outputControls
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .frame(height: Metrics.settingsRowHeight)
            }
        }
    }

    private var toolSettings: some View {
        let tool = viewModel.imageTool
        return HStack(spacing: 12) {
            // 黒塗りと四角のようにアイコンが似た道具を取り違えないよう、名前は必ず出す
            Label(tool.label, systemImage: tool.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(width: Metrics.toolNameWidth, alignment: .leading)

            if tool.usesStyle {
                colorSwatches(for: tool)
                Rectangle()
                    .fill(Color.primary.opacity(0.15))
                    .frame(width: 1, height: 16)
                styleDetail(for: tool)
            } else {
                // 隠す道具とトリミングは色も粗さも選ばせない。
                // 半透明の色や粗さの足りないモザイクで「隠したつもり」を作らないため
                Text(tool.hint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: Metrics.settingsMinWidth, alignment: .leading)
    }

    private func colorSwatches(for tool: ImageTool) -> some View {
        // ハイライターは白と黒を除く 4 色。半透明の白黒は線として見えない
        let choices = tool == .highlighter ? Array(StrokeColor.choices.prefix(4)) : StrokeColor.choices
        return HStack(spacing: 4) {
            ForEach(choices) { choice in
                ImageColorSwatch(
                    choice: choice,
                    isSelected: viewModel.imageColor == choice.color,
                    action: { viewModel.imageColor = choice.color }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("色")
    }

    @ViewBuilder
    private func styleDetail(for tool: ImageTool) -> some View {
        switch tool {
        case .text:
            // 文字は太さの三段階ではなくピクセルで指定する。
            // 貼り付け先で並ぶ他の文字と大きさを揃えたいことが多く、
            // 「中」では画像ごとに何ピクセルになるのかが分からない
            ImageTextSizeField(
                size: viewModel.imageTextSize,
                range: textSizeRange,
                onChange: viewModel.setImageTextSize,
                isEditing: $viewModel.isEditingImageTextSize
            )
        case .stamp:
            HStack(spacing: 10) {
                SegmentedChoice(
                    options: StrokeWeight.allCases,
                    selection: viewModel.imageWeight,
                    accessibilityName: "番号の大きさ",
                    title: \.stampLabel,
                    onSelect: { viewModel.imageWeight = $0 }
                )
                Text("次は \(ImageEditRules.nextStampNumber(in: viewModel.imageEdits))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        default:
            SegmentedChoice(
                options: StrokeWeight.allCases,
                selection: viewModel.imageWeight,
                accessibilityName: "太さ",
                title: \.label,
                onSelect: { viewModel.imageWeight = $0 }
            )
        }
    }

    /// 指定できる文字の大きさ。読み込みが終わるまでは上限が決まらないので動かせない
    private var textSizeRange: ClosedRange<Int> {
        let lower = Int(ImageEditRules.minFontSize)
        guard let source = viewModel.editingImage else { return lower...lower }
        return lower...Int(ImageEditRules.maxFontSize(forImageSize: source.size))
    }

    /// 書き出しの操作。寸法のボタンでリサイズ欄を開き、形式のメニューで変換してコピーする
    private var outputControls: some View {
        let isLoaded = viewModel.editingImage != nil
        return HStack(spacing: 8) {
            Button { viewModel.toggleResizePanel() } label: {
                HStack(spacing: 5) {
                    Text(outputSizeLabel)
                        .monospacedDigit()
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(viewModel.isResizePanelOpen ? 180 : 0))
                }
            }
            .anchorPreference(key: ResizeButtonAnchorKey.self, value: .bounds) { $0 }
            .help("書き出す大きさを変えます（トリミングとリサイズを反映した大きさ）")
            .accessibilityLabel("書き出す大きさ \(outputSizeLabel)")

            Menu("形式を選んでコピー") {
                ForEach(viewModel.imageExportFormats, id: \.self) { format in
                    Button(format.label) { viewModel.copyExportedImage(as: format) }
                }
            }
            .fixedSize()
            .help("編集後の画像を選んだ形式でクリップボードへコピーします。履歴への保存は常に PNG です")
        }
        .disabled(!isLoaded)
    }

    /// 切り抜きとリサイズを反映した、書き出し後の大きさ
    private var outputSizeLabel: String {
        guard viewModel.editingImage != nil else { return "読み込み中…" }
        let size = viewModel.imageOutputSize
        return ImageEditRules.sizeLabel(pixelWidth: Int(size.width), pixelHeight: Int(size.height)) + " px"
    }

    // MARK: - リサイズ欄

    /// リサイズ欄は寸法のボタンの真上に重ねる。開いている間は欄の外のクリックを
    /// すべてここで受け止めて欄だけを閉じ、キャンバスへは通さない（番号や点を打たない）
    @ViewBuilder
    private func resizePanelLayer(anchor: Anchor<CGRect>?) -> some View {
        if viewModel.isResizePanelOpen, let anchor {
            GeometryReader { proxy in
                let button = proxy[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { viewModel.closeResizePanel() }

                    ImageResizePanel(viewModel: viewModel)
                        .frame(
                            width: max(button.maxX, ImageResizePanel.width),
                            height: max(0, button.minY - Metrics.resizePanelGap),
                            alignment: .bottomTrailing
                        )
                }
            }
        }
    }
}
