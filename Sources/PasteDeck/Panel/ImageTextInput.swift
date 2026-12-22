import AppKit
import PasteCore
import SwiftUI

/// 画像に書き込む文字の入力欄（複数行）。
///
/// SwiftUI の `TextField` は行送りを整数ポイントに丸め、値を指定する手段もないため、
/// 行が増えるほど確定後の文字とずれる。`NSTextView` を包み、行の高さとベースラインを
/// `ImageTextStyle` に揃える。
///
/// 欄の中身を外から書き換える経路は持たない。変換中の文字を書き戻しで消さないためで、
/// 別の文字を入力し始めるときは、呼び出し側が `id` を変えて欄ごと作り直す
struct ImageTextInput: NSViewRepresentable {
    /// 打った文字。変換中の文字も含む
    @Binding var text: String
    let placeholder: String
    /// 文字の大きさ（表示ポイント）
    let fontSize: CGFloat
    let color: StrokeColor

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // 画像の端に近くて欄に収まらないときだけ、打っている位置までスクロールする
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false

        let textView = ImageTextView.make(placeholder: placeholder)
        textView.delegate = context.coordinator
        textView.string = text
        textView.apply(fontSize: fontSize, color: color)
        let coordinator = context.coordinator
        textView.onTextChange = { [weak coordinator] in coordinator?.textChanged(to: $0) }
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        (scrollView.documentView as? ImageTextView)?.apply(fontSize: fontSize, color: color)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        // 欄を片付けるときに変換が打ち切られると、次に出した欄の文字として届いてしまう
        (scrollView.documentView as? ImageTextView)?.onTextChange = nil
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        /// ウインドウの取り消し履歴を使うと、欄を閉じたあとも打った文字の取り消しが残り、
        /// 検索欄の ⌘Z に混ざる
        private let undoManager = UndoManager()

        init(text: Binding<String>) {
            self.text = text
        }

        func textChanged(to string: String) {
            guard text.wrappedValue != string else { return }
            text.wrappedValue = string
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        /// Tab は 1 行の入力欄だったときと同じく、次の欄へ移るキーにする
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            default:
                return false
            }
        }
    }
}

/// 行の高さとベースラインを固定した入力欄
final class ImageTextView: NSTextView, NSLayoutManagerDelegate {
    /// 中身が変わるたびに呼ぶ。変換中の文字の変化も含む
    var onTextChange: ((String) -> Void)?

    private var placeholder = ""
    private var fontSize: CGFloat = 0
    private var color: StrokeColor = .marker

    static func make(placeholder: String) -> ImageTextView {
        // 行の高さは NSLayoutManager の delegate で決めるため、TextKit 1 で作る
        let view = ImageTextView(usingTextLayoutManager: false)
        view.placeholder = placeholder
        view.setAccessibilityLabel("書き込む文字")
        view.setAccessibilityPlaceholderValue(placeholder)
        view.layoutManager?.delegate = view

        // 折り返さない。改行は打ったものと貼り付けたものだけにする
        let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.size = unlimited
        view.textContainerInset = .zero
        view.minSize = .zero
        view.maxSize = unlimited
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width, .height]

        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.usesFindBar = false
        // 打ったとおりに書き込む。引用符やダッシュの置き換えは、コマンドや記号を写すときに困る
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        return view
    }

    /// 文字の大きさと色を変える。打っている途中の文字と、変換中の文字は保つ
    func apply(fontSize: CGFloat, color: StrokeColor) {
        guard fontSize != self.fontSize || color != self.color else { return }
        self.fontSize = fontSize
        self.color = color

        defaultParagraphStyle = ImageTextStyle.paragraphStyle(fontSize: fontSize)
        restyle()
        let whole = NSRange(location: 0, length: textStorage?.length ?? 0)
        layoutManager?.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
    }

    /// 書体と色を、いまの文字全体とこれから打つ文字に当てる
    private func restyle() {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: ImageTextStyle.font(size: fontSize),
            .foregroundColor: NSColor(cgColor: color.cgColor) ?? .labelColor,
            .paragraphStyle: ImageTextStyle.paragraphStyle(fontSize: fontSize),
        ]
        typingAttributes = attributes
        textStorage?.addAttributes(attributes, range: NSRange(location: 0, length: textStorage?.length ?? 0))
    }

    // MARK: - フォーカス

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // SwiftUI が画面を組み立てている最中にフォーカスを移すと取り消されるため、次の周回で移す
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    // MARK: - 文字の変化

    override func didChangeText() {
        super.didChangeText()
        textDidUpdate()
    }

    /// 変換中の文字が変わっても `didChangeText` は呼ばれない。拾わないと、
    /// 変換が終わるまで欄が伸びず、打っている文字が欄の外へはみ出す
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        textDidUpdate()
    }

    /// 貼り付けとドロップ。書式を捨て、行数と文字数を上限で切ってから入れる
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let string = pboard.string(forType: .string) else { return false }
        insertText(ImageEditRules.pastableText(string), replacementRange: rangeForUserTextChange)
        return true
    }

    private func textDidUpdate() {
        // 変換で入った英数字は、置き換えた日本語の書体を引き継ぐ。確定後と幅が変わるので当て直す
        if !hasMarkedText() { restyle() }
        // 空かどうかで、欄全体に描く見本の文字の有無が変わる
        needsDisplay = true
        onTextChange?(string)
    }

    // MARK: - 行の高さと描画

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let lineHeight = ImageEditRules.textLineHeight(fontSize: fontSize)
        lineFragmentRect.pointee.size.height = lineHeight
        lineFragmentUsedRect.pointee.size.height = lineHeight
        baselineOffset.pointee = ImageTextStyle.baselineOffset(fontSize: fontSize)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        ImageTextStyle.draw(
            placeholder,
            at: .zero,
            fontSize: fontSize,
            color: StrokeColor(red: color.red, green: color.green, blue: color.blue, alpha: 0.4),
            in: context
        )
    }
}
