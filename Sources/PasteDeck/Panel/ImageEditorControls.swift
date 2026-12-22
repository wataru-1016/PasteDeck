import AppKit
import PasteCore
import SwiftUI

// 画像編集（⌘E）の画面を組み立てる小さな部品。配置は `ImageEditorOverlay` が受け持つ

// MARK: - 道具のボタン

/// 上段に並べる、丸いアイコンの下にキーを添えたボタン。選択中の道具だけをアクセントカラーで塗る
struct ImageToolButton: View {
    let tool: ImageTool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbolName)
        }
        .buttonStyle(CircleIconButtonStyle(key: tool.shortcutKey, isSelected: isSelected))
        .help(tool.helpText)
        .accessibilityLabel(tool.label)
        .accessibilityHint(tool.hint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 道具の列の左端に置く「選択」。置いた注釈を選んで直すモードに入る
struct ImageSelectButton: View {
    static let label = "選択"
    static let symbolName = "cursorarrow"
    static let hint = "置いた注釈を押して選ぶと、動かす・直す・消すことができます"
    private static let shortcutKey = "V"

    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: Self.symbolName)
        }
        .buttonStyle(CircleIconButtonStyle(key: Self.shortcutKey, isSelected: isSelected))
        .help("\(Self.label)（\(Self.shortcutKey)）\n\(Self.hint)")
        .accessibilityLabel(Self.label)
        .accessibilityHint(Self.hint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 道具の列の右端に置く「元に戻す」
struct ImageUndoButton: View {
    private static let shortcutKey = "⌘Z"

    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.backward")
        }
        .buttonStyle(CircleIconButtonStyle(key: Self.shortcutKey, isSelected: false))
        .disabled(!isEnabled)
        .help("元に戻す（\(Self.shortcutKey)）")
        .accessibilityLabel("元に戻す")
    }
}

/// 画像編集のボタンに添えるキー。押す前にキーが分かるよう、名前やアイコンより薄い文字で出す。
///
/// `KeycapView` の等幅の字体は使わない。`⇧⌘↩` のように記号が続くと、詰まって読み取れない。
/// 色は決めず、ボタンの文字の色を薄めて使う。青いボタンの上でも、無効で灰色になったときも読める
struct ImageButtonKey: View {
    private static let fontSize: CGFloat = 11
    private static let opacity: Double = 0.7
    private static let dimmedOpacity: Double = 0.3

    let key: String
    let isDimmed: Bool

    var body: some View {
        Text(key)
            .font(.system(size: Self.fontSize, weight: .medium))
            .fixedSize()
            .opacity(isDimmed ? Self.dimmedOpacity : Self.opacity)
            // 読み上げでは、名前だけを伝える。キーはツールチップの文でも伝わる
            .accessibilityHidden(true)
    }
}

/// 丸いアイコンの下にキーを添えたボタン。ポインタを合わせると薄く、押している間は濃く地を敷く
struct CircleIconButtonStyle: ButtonStyle {
    static let diameter: CGFloat = 30
    /// アイコンとキーの間隔。道具の列の枠はアイコンだけを囲むので、枠の下へ出る分だけ離す
    fileprivate static let keySpacing: CGFloat = 5
    fileprivate static let keyHeight: CGFloat = 12
    /// ボタン全体の高さ。画像を置ける範囲の計算（`ImageEditorOverlay.chrome`）にも使う
    static let height = diameter + keySpacing + keyHeight

    let key: String
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        CircleIconButtonBody(configuration: configuration, key: key, isSelected: isSelected)
    }
}

private struct CircleIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let key: String
    let isSelected: Bool

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: CircleIconButtonStyle.keySpacing) {
            configuration.label
                .font(.system(size: 14, weight: .medium))
                .frame(width: CircleIconButtonStyle.diameter, height: CircleIconButtonStyle.diameter)
                .background(Circle().fill(fill))
                .foregroundStyle(foreground)
            // いくつも並ぶので、押せるときも薄いままにして、アイコンより目立たせない
            ImageButtonKey(key: key, isDimmed: true)
                .frame(width: CircleIconButtonStyle.diameter, height: CircleIconButtonStyle.keyHeight)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isSelected)
    }

    private var fill: Color {
        if isSelected { return configuration.isPressed ? Color.accentColor.opacity(0.8) : .accentColor }
        guard isEnabled else { return .clear }
        if configuration.isPressed { return Color.primary.opacity(0.16) }
        return isHovered ? Color.primary.opacity(0.08) : .clear
    }

    private var foreground: Color {
        if isSelected { return .white }
        return isEnabled ? .primary : Color.secondary.opacity(0.6)
    }
}

// MARK: - 色と段階の選択

/// 色の選択。白を選んでも見失わないよう、常に縁取りを付ける
struct ImageColorSwatch: View {
    static let size: CGFloat = 22
    let choice: StrokeColorChoice
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(choice.color.swiftUIColor)
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                .padding(3)
                .overlay(
                    Circle().stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(choice.name)
        .accessibilityLabel(choice.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 「細・中・太」のような少数の段階から 1 つ選ぶ部品。
///
/// 標準の `.segmented` は、窓を前面にしないパネルでは選択中の色が出るか未確認のため、
/// 選択中の段をアクセントカラーで塗る形を自前で描く
struct SegmentedChoice<Value: Hashable>: View {
    let options: [Value]
    let selection: Value?
    let accessibilityName: String
    let title: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        let inner = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button { onSelect(option) } label: {
                    Text(title(option))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .frame(minWidth: 24)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(inner.fill(isSelected ? Color.accentColor : Color.clear))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .contentShape(inner)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}

// MARK: - 数値の入力欄

/// 数値を打つ小さな欄。打っている間は外へ知らせ、キー操作の意味を切り替えさせる
/// （数字が道具の切り替えにならない、esc で編集画面ごと閉じない）
struct ImageNumberField: View {
    let value: Binding<Int>
    let width: CGFloat
    @Binding var isEditing: Bool
    /// 打っている途中の値を確定する処理の預け先（`ImageEditorModel.commitPendingNumber()`）
    @Binding var pendingCommit: (() -> Void)?

    @FocusState private var focused: Bool
    /// 打っている途中の文字列。値へ書き込むのは確定したときだけ。
    ///
    /// 数値を TextField に直接結ぶと、確定する前に欄が画面から外れたとき
    /// （欄の外を押してリサイズ欄を閉じた、ボタンで道具を替えた）に打った値が捨てられる。
    /// 文字列を自前で持ち、外れる時点でも明示的に確定する
    @State private var text = ""

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(shape.fill(Color.primary.opacity(0.07)))
            .overlay(shape.stroke(focused ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .onAppear { text = Self.format(value.wrappedValue) }
            .onSubmit { focused = false }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
                isEditing = isFocused
            }
            // キー操作側（esc / ↩）からフォーカスを外させる。外れた時点で打った値が確定する
            .onChange(of: isEditing) { _, editing in
                if !editing { focused = false }
            }
            // 欄の確定は、フォーカスが外れたあとの画面の更新まで待たされる。
            // 保存のボタンを押したときのように待てない場面のために、確定の処理を先に預けておく
            .onChange(of: text) { _, typed in
                if focused { pendingCommit = { Self.write(typed, to: value) } }
            }
            // スライダーや ▲▼ で値が変わったら表示を追従させる。打っている途中は上書きしない
            .onChange(of: value.wrappedValue) { _, newValue in
                if !focused { text = Self.format(newValue) }
            }
            .onDisappear { commit() }
    }

    /// 打った文字列を値として確定し、表示を確定後の値（範囲へ丸めたもの）に揃える
    private func commit() {
        pendingCommit = nil
        Self.write(text, to: value)
        text = Self.format(value.wrappedValue)
    }

    /// 読めない文字列や値が変わらないときは書き込まない（割合での指定を幅の指定に変えない）
    private static func write(_ text: String, to value: Binding<Int>) {
        guard let typed = ImageEditRules.typedPixels(text), typed != value.wrappedValue else { return }
        value.wrappedValue = typed
    }

    /// 桁区切りは付けない。区切りの記号は地域の設定で変わり（1,920 / 1.920）、
    /// 読み戻すときに取り違えるため。隣の寸法の表示（1920 × 1080）とも揃う
    private static func format(_ number: Int) -> String {
        String(number)
    }
}

/// 名前と ▲▼ が付いた数値の欄（文字サイズ・開始番号）
struct ImageSteppedField: View {
    let title: String
    var unit: String?
    /// 読み上げでの欄の名前。単位は記号ではなく言葉で伝える
    let accessibilityName: String
    let value: Binding<Int>
    let range: ClosedRange<Int>
    let step: Int
    @Binding var isEditing: Bool
    @Binding var pendingCommit: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            caption(title)
            ImageNumberField(value: value, width: 34, isEditing: $isEditing, pendingCommit: $pendingCommit)
                .accessibilityLabel(accessibilityName)
            if let unit { caption(unit) }
            Stepper("", value: value, in: range, step: step)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel("\(title)を増減")
            if isEditing {
                InlineKeyHint(items: [KeyHintItem(key: "↩", label: "確定")])
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }
}

// MARK: - キー案内

struct KeyHintItem: Hashable {
    let key: String
    let label: String
}

/// 文字や数値を打っている間だけ、その場に出すキーの案内。
/// 押せない案内なので、ボタンに見えないよう枠は付けずにキーの面だけを敷く
struct InlineKeyHint: View {
    let items: [KeyHintItem]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                HStack(spacing: 3) {
                    Text(item.key)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.1))
                        )
                    Text(item.label)
                        .font(.system(size: 11))
                }
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - リサイズ欄

/// 寸法のボタンの位置。リサイズ欄をボタンの真上に出すのに使う
struct ResizeButtonAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// 書き出す大きさを決める欄。別ウィンドウやポップオーバーにすると、パネルが key を失って
/// 閉じてしまうため、編集画面の中に重ねて出す
struct ImageResizePanel: View {
    static let width: CGFloat = 300
    private static let percentChoices = [25, 50, 75, 100]

    @ObservedObject var editor: ImageEditorModel

    private var outputWidth: Binding<Int> {
        Binding(
            get: { Int(editor.imageOutputSize.width) },
            set: { editor.setResizeWidth($0) }
        )
    }

    private var percent: Binding<Double> {
        Binding(
            get: { Double(editor.imageResizePercent) },
            set: { editor.setResizePercent(Int($0.rounded())) }
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("書き出す大きさ")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Text(sizeLabel)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            SegmentedChoice(
                options: Self.percentChoices,
                selection: editor.imageResizePercent,
                accessibilityName: "割合",
                title: { "\($0)%" },
                onSelect: editor.setResizePercent
            )

            HStack(spacing: 8) {
                Slider(value: percent, in: 1...100, step: 1)
                    .controlSize(.small)
                    .accessibilityLabel("割合")
                Text("\(editor.imageResizePercent)%")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            HStack(spacing: 4) {
                Text("幅")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                ImageNumberField(
                    value: outputWidth,
                    width: 56,
                    isEditing: $editor.isEditingImageWidth,
                    pendingCommit: $editor.pendingNumberCommit
                )
                    .accessibilityLabel("幅（ピクセル）")
                Text("px")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if editor.isEditingImageWidth {
                    InlineKeyHint(items: [KeyHintItem(key: "↩", label: "確定")])
                } else {
                    Text("縦横比は保ちます")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(14)
        .frame(width: Self.width)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
    }

    private var sizeLabel: String {
        let size = editor.imageOutputSize
        return ImageEditRules.sizeLabel(pixelWidth: Int(size.width), pixelHeight: Int(size.height)) + " px"
    }
}

// MARK: - 編集カードの地

/// 編集カードの地。macOS 26 以降はガラス、それより前は半透明の素材を敷く。
///
/// どちらも画像の下には効かせない（キャンバスは不透明の地の上に描く）。
/// 黒塗りの塗り残しを確かめるときに、透けや映り込みが邪魔になるため
struct ImageEditorCardBackground: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.6)),
                    in: shape
                )
                .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
        } else {
            content
                // 素材の上に地の色を薄く重ね、背後の明るさに文字が埋もれないようにする
                .background {
                    ZStack {
                        shape.fill(.regularMaterial)
                        shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.6))
                    }
                }
                .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        }
    }
}
