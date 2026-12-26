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

    /// 道具を切り替える数字キー。`ImageEditingKeyHandler.tool(forKeyCode:)` と並びを合わせる
    var shortcutKey: String {
        guard let index = Self.allCases.firstIndex(of: self) else { return "" }
        return NumberKeyRules.toolKeyLabel(forIndex: index) ?? ""
    }

    /// ボタンのツールチップ。ボタンに出るのはアイコンとキーだけなので、名前と使い方をここで補う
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

    /// 保存のキー。割り当ては `ImageEditingKeyHandler.saveMode(for:)` と合わせる
    var shortcutKey: String {
        switch self {
        case .overwrite: return "⌘↩"
        case .addNew: return "⇧⌘↩"
        }
    }

    /// 押す前に取り違えないための補助説明。上書きは元の画像が戻せない
    var help: String {
        switch self {
        case .overwrite: return "元の画像を編集後の画像で置き換えます（\(shortcutKey)）"
        case .addNew: return "元の画像を残したまま、編集後の画像を履歴へ追加します（\(shortcutKey)）"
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
/// キー操作は `ImageEditingKeyHandler` が担当する
/// （⌘↩ で保存、⌘Z で取り消し、⇧⌘Z でやり直し、esc で中止、1〜9、0 で道具の切り替え、V で選択モード）
struct ImageEditorOverlay: View {
    private enum Metrics {
        static let cardPadding: CGFloat = 14
        /// カードの外側に空ける余白
        static let cardMargin: CGFloat = 20
        static let sectionSpacing: CGFloat = 12
        static let toolStripPadding: CGFloat = 3
        /// 道具の列の枠の高さ。アイコンだけを囲み、キーは枠の下に出す
        static let toolStripFrameHeight = CircleIconButtonStyle.diameter + toolStripPadding * 2
        /// 広い画面では横にも大きく使う。上限を設けているのは、際限なく広げると
        /// 縦長の画像で左右がただの余白になり、道具の並びだけが遠くなるため
        static let maxCardWidth: CGFloat = 1440
        /// 下段 1 行の高さ。道具を切り替えても変えず、キャンバスを上下に動かさない
        static let settingsRowHeight: CGFloat = 28
        static let settingsRowSpacing: CGFloat = 8
        /// 下段左（道具の設定）の幅の下限。最も幅を取る番号の道具に合わせて確保し、
        /// 道具によって下段が 1 行と 2 行の間で切り替わらないようにする
        static let settingsMinWidth: CGFloat = 620
        static let toolNameWidth: CGFloat = 112
        /// リサイズ欄と寸法のボタンの間隔
        static let resizePanelGap: CGFloat = 8
    }

    private static let cancelKey = "esc"

    /// 下段の設定と出力が 1 行に並ぶ、いちばん狭い窓の幅。
    /// 要る幅は 1030pt（出力の寸法が「5000 × 5000 px」のとき）で、桁が増える分の余裕を足してある。
    /// 内訳は、古い見た目の標準部品での実測 1000pt と、macOS 26 以降の見た目で広がる 30pt
    /// （寸法のボタン 8・形式のメニュー 16・番号の ▲▼ 6）
    static let minSingleRowWidth: CGFloat = 1050

    /// この幅の窓で、画像を置けない部分（上段・下段・余白）が占める幅と高さの合計。
    /// 窓を画像に合わせる計算（`PanelLayout.imageEditingSize`）に使う
    static func chrome(windowWidth: CGFloat) -> CGSize {
        let margins = (Metrics.cardMargin + Metrics.cardPadding + ImageEditCanvas.margin) * 2
        let topBar = Metrics.toolStripPadding + CircleIconButtonStyle.height
        let bottomBar = windowWidth >= minSingleRowWidth
            ? Metrics.settingsRowHeight
            : Metrics.settingsRowHeight * 2 + Metrics.settingsRowSpacing
        return CGSize(
            width: margins,
            height: margins + topBar + bottomBar + Metrics.sectionSpacing * 2
        )
    }

    /// 保存と中止だけに使う。表示する状態は `editor` から読む
    let viewModel: PanelViewModel
    @ObservedObject var editor: ImageEditorModel

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.55))
                .contentShape(Rectangle())
                // テキスト編集と違い、覆いを押しても閉じない。
                // 描き込みは打ち直しが利かず、誤って捨てる代償が大きい
                .onTapGesture { editor.closeResizePanel() }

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
        // 道具の並びと同じく、カードもパレットの大きさの倍率では変えない
        .modifier(OverlayCard(scale: 1))
        .padding(Metrics.cardMargin)
    }

    // MARK: - 上段（キャンセル・道具・保存）

    /// 幅が足りないときは、左右のボタンのキーを省く。残すと「上書き保存」の文字が切れる
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topBar(showsButtonKeys: true)
            topBar(showsButtonKeys: false)
        }
    }

    private func topBar(showsButtonKeys: Bool) -> some View {
        // 左右のボタンは、キーを除いた道具の枠と縦の中央をそろえる
        HStack(alignment: .top, spacing: 12) {
            // 道具を中央に保つため、左右は同じ幅を取る。左の幅も、広いほうの保存のボタンで決める
            saveButtons(showsKeys: showsButtonKeys)
                .hidden()
                .overlay(alignment: .leading) { cancelButton(showsKey: showsButtonKeys) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Metrics.toolStripFrameHeight)

            toolStrip
                .fixedSize()

            saveButtons(showsKeys: showsButtonKeys)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: Metrics.toolStripFrameHeight)
        }
    }

    private func cancelButton(showsKey: Bool) -> some View {
        Button { viewModel.requestCancelEditing() } label: {
            buttonLabel("キャンセル", key: showsKey ? Self.cancelKey : nil, isKeyActive: isCancelKeyActive)
        }
        .fixedSize()
        .help("編集をやめて閉じます（\(Self.cancelKey)）")
        .accessibilityLabel("キャンセル")
    }

    private func saveButtons(showsKeys: Bool) -> some View {
        HStack(spacing: 8) {
            saveButton(.overwrite, showsKey: showsKeys)
            // 目立たせるのは、元の画像が残る新規保存のほうにする。上書きは取り消せないため、
            // 文字を読まずに押されやすい目立つボタンにはしない
            saveButton(.addNew, showsKey: showsKeys)
                .buttonStyle(.borderedProminent)
        }
        .fixedSize()
        .disabled(editor.editingImage == nil)
    }

    private func saveButton(_ mode: ImageSaveMode, showsKey: Bool) -> some View {
        Button { viewModel.commitImageEditing(mode: mode) } label: {
            // 保存のキーは、文字を打っている間も効く（文字を確定してから保存する）
            buttonLabel(mode.label, key: showsKey ? mode.shortcutKey : nil, isKeyActive: !editor.isEditingNumber)
        }
        .help(mode.help)
        .accessibilityLabel(mode.label)
    }

    private func buttonLabel(_ title: String, key: String?, isKeyActive: Bool) -> some View {
        HStack(spacing: 5) {
            Text(title)
            if let key {
                // 文字や数値を打っている間など、押してもこのボタンの動作にならない間は薄くする
                ImageButtonKey(key: key, isDimmed: !isKeyActive)
            }
        }
    }

    /// esc で編集画面が閉じるか。閉じない間は、入力・リサイズ欄・注釈の選択のどれか 1 つだけをやめる
    /// （`ImageEditingKeyHandler.handleEscape()` と合わせる）
    private var isCancelKeyActive: Bool {
        !editor.isTypingImageText && !editor.isEditingNumber
            && !editor.isResizePanelOpen && editor.selectedAnnotation == nil
    }

    /// 道具の並び。左端に「選択」、右端に「元に戻す」「やり直す」を置き、間は用途のまとまりごとに区切る。
    /// 枠はアイコンだけを囲む。キーまで囲むと枠が太くなり、道具よりも枠とキーが目立つ
    private var toolStrip: some View {
        HStack(alignment: .top, spacing: 2) {
            ImageSelectButton(isSelected: editor.isSelectMode) { editor.enterSelectMode() }
            ForEach(ImageToolGroup.allCases, id: \.self) { group in
                stripDivider
                HStack(spacing: 2) {
                    ForEach(group.tools, id: \.self) { tool in
                        ImageToolButton(
                            tool: tool,
                            // 選択モードでは、押しても描かないので、どの道具も選択中に見せない
                            isSelected: !editor.isSelectMode && editor.imageTool == tool
                        ) {
                            editor.chooseTool(tool)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(group.label)
            }
            stripDivider
            HStack(spacing: 2) {
                ImageHistoryButton(direction: .undo, isEnabled: editor.imageHistory.canUndo) {
                    editor.undoImageEdit()
                }
                ImageHistoryButton(direction: .redo, isEnabled: editor.canRedoImageEdit) {
                    editor.redoImageEdit()
                }
            }
        }
        .padding([.horizontal, .top], Metrics.toolStripPadding)
        .background(alignment: .top) {
            Capsule()
                .fill(Color.primary.opacity(0.06))
                .frame(height: Metrics.toolStripFrameHeight)
        }
    }

    private var stripDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.15))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 5)
            .frame(height: CircleIconButtonStyle.diameter)
    }

    // MARK: - キャンバス

    private var canvas: some View {
        ZStack {
            // 画像の下は、カードの地と違う不透明の色にする。画像の余白とカードの境目が分かる
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor))

            if let source = editor.editingImage {
                ImageEditCanvas(
                    source: source,
                    content: editor.displayedContent,
                    draft: editor.imageDraft,
                    selection: editor.framedAnnotation,
                    textEntry: editor.visibleTextEntry,
                    text: $editor.imageText,
                    textColor: editor.entryColor,
                    textFontSize: editor.entryFontSize,
                    onDragChanged: editor.canvasDragChanged,
                    onDragEnded: editor.canvasDragEnded
                )
                .padding(ImageEditCanvas.margin)
            } else if let error = editor.imageEditError {
                warning(error)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 知らせは画像の上に重ね、出入りでキャンバスの大きさを変えない。
        // 重なった部分からも描き始められるよう、クリックは下のキャンバスへ通す
        .overlay(alignment: .top) {
            if editor.editingImage != nil, let error = editor.imageEditError {
                warning(error)
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let feedback = editor.imageExportFeedback {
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
        HStack(spacing: 12) {
            if let settings = editor.styleSettings {
                // 黒塗りと四角のようにアイコンが似た道具を取り違えないよう、名前は必ず出す
                settingsTitle(settings.tool.label, symbolName: settings.tool.symbolName)

                if settings.tool.usesStyle {
                    colorSwatches(for: settings)
                    Rectangle()
                        .fill(Color.primary.opacity(0.15))
                        .frame(width: 1, height: 16)
                    // 効く先が変わったら欄ごと作り直す。打っている途中の数値は、
                    // 消える前の欄が元の先へ確定する
                    styleDetail(for: settings).id(settings.target)
                } else {
                    // 隠す道具とトリミングは色も粗さも選ばせない。
                    // 半透明の色や粗さの足りないモザイクで「隠したつもり」を作らないため
                    settingsHint(settings.tool.hint)
                }
            } else {
                settingsTitle(ImageSelectButton.label, symbolName: ImageSelectButton.symbolName)
                settingsHint(ImageSelectButton.hint)
            }
        }
        .frame(minWidth: Metrics.settingsMinWidth, alignment: .leading)
    }

    private func settingsTitle(_ title: String, symbolName: String) -> some View {
        Label(title, systemImage: symbolName)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .frame(width: Metrics.toolNameWidth, alignment: .leading)
    }

    private func settingsHint(_ hint: String) -> some View {
        Text(hint)
            .font(.system(size: 12))
            .foregroundStyle(Color.readableSecondary)
            .lineLimit(1)
    }

    private func colorSwatches(for settings: ImageStyleSettings) -> some View {
        // ハイライターは白と黒を除く 4 色。半透明の白黒は線として見えない
        let choices = settings.tool == .highlighter ? Array(StrokeColor.choices.prefix(4)) : StrokeColor.choices
        return HStack(spacing: 4) {
            ForEach(choices) { choice in
                ImageColorSwatch(
                    choice: choice,
                    // ハイライターは半透明にして描くので、実際に描く色どうしで比べる
                    isSelected: settings.color == settings.tool.color(selected: choice.color),
                    action: { editor.setColor(choice.color, for: settings.target) }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("色")
    }

    @ViewBuilder
    private func styleDetail(for settings: ImageStyleSettings) -> some View {
        switch settings.tool {
        case .text:
            // 文字は太さの三段階ではなくピクセルで指定する。
            // 貼り付け先で並ぶ他の文字と大きさを揃えたいことが多く、
            // 「中」では画像ごとに何ピクセルになるのかが分からない
            ImageSteppedField(
                title: "文字サイズ",
                unit: "px",
                accessibilityName: "文字サイズ（ピクセル）",
                value: Binding(
                    get: { Int(settings.fontSize.rounded()) },
                    set: { editor.setTextSize(CGFloat($0), for: settings.target) }
                ),
                range: textSizeRange,
                step: Int(ImageEditRules.fontSizeStep),
                isEditing: $editor.isEditingImageTextSize,
                pendingCommit: $editor.pendingNumberCommit
            )
        case .stamp:
            HStack(spacing: 10) {
                weightChoice(for: settings, name: "番号の大きさ", title: \.stampLabel)
                ImageSteppedField(
                    title: "開始番号",
                    accessibilityName: "開始番号",
                    value: Binding(
                        get: { editor.imageContent.stampStart },
                        set: { editor.setStampStart($0) }
                    ),
                    range: ImageEditRules.stampStartRange,
                    step: 1,
                    isEditing: $editor.isEditingStampStart,
                    pendingCommit: $editor.pendingNumberCommit
                )
                // 打っている間は、同じ場所に確定のキーの案内が出る
                if !editor.isEditingStampStart {
                    Text("次は \(ImageEditRules.nextStampNumber(in: editor.imageContent))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.readableSecondary)
                }
            }
        default:
            weightChoice(for: settings, name: "太さ", title: \.label)
        }
    }

    private func weightChoice(
        for settings: ImageStyleSettings,
        name: String,
        title: @escaping (StrokeWeight) -> String
    ) -> some View {
        SegmentedChoice(
            options: StrokeWeight.allCases,
            selection: settings.weight,
            accessibilityName: name,
            title: title,
            onSelect: { editor.setWeight($0, for: settings.target) }
        )
    }

    /// 指定できる文字の大きさ。読み込みが終わるまでは上限が決まらないので動かせない
    private var textSizeRange: ClosedRange<Int> {
        let lower = Int(ImageEditRules.minFontSize)
        guard let source = editor.editingImage else { return lower...lower }
        return lower...Int(ImageEditRules.maxFontSize(forImageSize: source.size))
    }

    /// 書き出しの操作。寸法のボタンでリサイズ欄を開き、形式のメニューで変換してコピーする
    private var outputControls: some View {
        let isLoaded = editor.editingImage != nil
        return HStack(spacing: 8) {
            Button { editor.toggleResizePanel() } label: {
                HStack(spacing: 5) {
                    Text(outputSizeLabel)
                        .monospacedDigit()
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(editor.isResizePanelOpen ? 180 : 0))
                }
            }
            .anchorPreference(key: ResizeButtonAnchorKey.self, value: .bounds) { $0 }
            .help("書き出す大きさを変えます（トリミングとリサイズを反映した大きさ）")
            .accessibilityLabel("書き出す大きさ \(outputSizeLabel)")

            Menu("形式を選んでコピー") {
                ForEach(editor.imageExportFormats, id: \.self) { format in
                    Button(format.label) { editor.copyExportedImage(as: format) }
                }
            }
            .fixedSize()
            .help("編集後の画像を選んだ形式でクリップボードへコピーします。履歴への保存は常に PNG です")
        }
        .disabled(!isLoaded)
    }

    /// 切り抜きとリサイズを反映した、書き出し後の大きさ
    private var outputSizeLabel: String {
        guard editor.editingImage != nil else { return "読み込み中…" }
        let size = editor.imageOutputSize
        return ImageEditRules.sizeLabel(pixelWidth: Int(size.width), pixelHeight: Int(size.height)) + " px"
    }

    // MARK: - リサイズ欄

    /// リサイズ欄は寸法のボタンの真上に重ねる。開いている間は欄の外のクリックを
    /// すべてここで受け止めて欄だけを閉じ、キャンバスへは通さない（番号や点を打たない）
    @ViewBuilder
    private func resizePanelLayer(anchor: Anchor<CGRect>?) -> some View {
        if editor.isResizePanelOpen, let anchor {
            GeometryReader { proxy in
                let button = proxy[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { editor.closeResizePanel() }

                    ImageResizePanel(editor: editor)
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
