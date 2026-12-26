import AppKit
import PasteCore

/// 画像編集（⌘E）中のキー操作。`PanelController` が受けたキーのうち、画像編集中のものを引き受ける
struct ImageEditingKeyHandler {
    /// 矢印キーで動かす量（画像ピクセル）。⇧ を押している間は大きく動かす
    private static let nudgeStep: CGFloat = 1
    private static let largeNudgeStep: CGFloat = 10

    let viewModel: PanelViewModel
    /// 改行を差し込む先を求める。押された時点で入力中の欄を使う
    let firstResponder: () -> NSResponder?

    private var editor: ImageEditorModel { viewModel.imageEditor }

    /// 消費したら nil、入力欄やメインメニューへ流すならイベントを返す。
    ///
    /// 文字と数値の欄を出していない間は、⌘ を伴わないキーをここですべて消費する。通してしまうと
    /// 編集画面の裏で検索が絞り込まれ、閉じたときに履歴の並びが変わってしまう。
    /// ⌘Z と ⇧⌘Z も横取りする（メインメニューの「取り消す」「やり直す」はテキスト欄向けのため）
    func handle(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> NSEvent? {
        // 数値欄が先。文字の入力欄を出したまま大きさを変えることがあり、
        // そのとき打った数字は道具の切り替えではなく数値欄へ届かなければならない
        if editor.isEditingImageWidth {
            if [53, 36, 76].contains(event.keyCode) { editor.isEditingImageWidth = false; return nil }
            return event
        }
        if editor.isEditingImageTextSize || editor.isEditingStampStart {
            return handleNumberKey(event)
        }
        if editor.isTypingImageText {
            return handleTextKey(event, modifiers: modifiers)
        }
        if let delta = Self.nudge(forKeyCode: event.keyCode, modifiers: modifiers) {
            editor.nudgeSelection(by: delta, isRepeat: event.isARepeat)
            return nil
        }

        switch event.keyCode {
        case 53:  // esc
            handleEscape()
            return nil
        case 36, 76:  // return / keypad enter
            guard modifiers.contains(.command) else { return nil }
            viewModel.commitImageEditing(mode: Self.saveMode(for: modifiers))
            return nil
        case 6 where modifiers == .command:  // ⌘Z
            editor.undoImageEdit()
            return nil
        case 6 where modifiers == [.command, .shift]:  // ⇧⌘Z
            editor.redoImageEdit()
            return nil
        case 9 where modifiers.isEmpty:  // V
            editor.enterSelectMode()
            return nil
        default:
            if modifiers.isEmpty {
                handlePlainKey(event.keyCode)
                return nil
            }
            // ⌘Q などアプリ全体のキー等価はメインメニューへ通す
            return modifiers.contains(.command) ? event : nil
        }
    }

    /// 1 回の esc で戻るのは 1 段だけにする。編集画面ごと閉じると描き込みが消える
    private func handleEscape() {
        if editor.isResizePanelOpen {
            editor.closeResizePanel()
        } else if editor.selectedAnnotation != nil {
            editor.deselect()
        } else {
            viewModel.requestCancelEditing()
        }
    }

    private func handlePlainKey(_ keyCode: UInt16) {
        switch keyCode {
        case 51, 117:  // ⌫ / Delete
            editor.deleteSelection()
        default:
            if let tool = Self.tool(forKeyCode: keyCode) { editor.chooseTool(tool) }
        }
    }

    /// 文字の大きさと開始番号を打ち込んでいる間のキー操作。
    ///
    /// ↩ と esc はどちらも「数値を確定して欄から抜ける」にする。esc をそのまま通すと
    /// 数値を打ち直しただけのつもりで編集画面ごと閉じてしまい、描き込みが消える
    private func handleNumberKey(_ event: NSEvent) -> NSEvent? {
        switch event.keyCode {
        case 53, 36, 76:  // esc / return / keypad enter
            editor.endNumberEditing()
            return nil
        default:
            return event
        }
    }

    /// 文字を書き込んでいる間のキー操作。
    /// 打った文字が入力欄へ届くよう、確定（↩）・改行（⇧↩ と ⌥↩）・取り消し（esc）・
    /// 文字サイズの増減（⌘+ と ⌘-）以外はすべて通す
    private func handleTextKey(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> NSEvent? {
        if changeFontSize(event, modifiers: modifiers) { return nil }
        switch event.keyCode {
        case 53:  // esc
            editor.cancelImageText()
            return nil
        case 36, 76:  // return / keypad enter
            if modifiers == .shift || modifiers == .option {
                // 入力欄がどのキーを改行とみなすかは、利用者のキー割り当ての設定で変わりうる。
                // イベントを通さず、改行を直に頼む
                firstResponder()?.tryToPerform(
                    #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                    with: nil
                )
                return nil
            }
            editor.commitImageText()
            // ⌘↩ は編集全体の保存でもある。文字を確定してからそのまま保存する
            if modifiers.contains(.command) {
                viewModel.commitImageEditing(mode: Self.saveMode(for: modifiers))
            }
            return nil
        default:
            return event
        }
    }

    /// 画像に文字を打っている間の ⌘+ と ⌘- なら、大きさを変えて true を返す。
    /// 日本語入力の変換中は `handle` を通らないので、これだけを直に呼ぶ
    func changeFontSize(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard editor.isTypingImageText, !editor.isEditingImageTextSize,
              let step = Self.fontSizeStep(for: event, modifiers: modifiers)
        else { return false }
        editor.changeEntryFontSize(by: step)
        return true
    }

    /// ⌘+ と ⌘- なら、文字サイズの増減。⇧ で変わる前とあとの文字の、両方を見る。
    /// JIS 配列の ⇧⌘; は、片方が `;` のままで、もう片方だけが `+` になる
    private static func fontSizeStep(for event: NSEvent, modifiers: NSEvent.ModifierFlags) -> CGFloat? {
        guard modifiers == .command || modifiers == [.command, .shift] else { return nil }
        return ImageEditRules.fontSizeStep(
            forKeyCharacters: [event.charactersIgnoringModifiers, event.characters].compactMap { $0 },
            isShifted: modifiers.contains(.shift)
        )
    }

    /// ⌘↩ は上書き、⇧⌘↩ は新規。⇧ の有無だけで元画像が残るかどうかが変わるため、
    /// 判定は 1 か所に置いて呼び出し側で書き分けない
    private static func saveMode(for modifiers: NSEvent.ModifierFlags) -> ImageSaveMode {
        modifiers.contains(.shift) ? .addNew : .overwrite
    }

    /// 1〜9、0 でツールバーの道具を切り替える。
    private static func tool(forKeyCode keyCode: UInt16) -> ImageTool? {
        guard let index = NumberKeyRules.toolIndex(forKeyCode: keyCode),
              index < ImageTool.allCases.count
        else { return nil }
        return ImageTool.allCases[index]
    }

    /// 矢印キーで動かす向きと量。⇧ 以外の修飾キーを伴うときは動かさない
    private static func nudge(forKeyCode keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> CGVector? {
        guard modifiers.isEmpty || modifiers == .shift else { return nil }
        let step = modifiers == .shift ? largeNudgeStep : nudgeStep
        switch keyCode {
        case 123: return CGVector(dx: -step, dy: 0)
        case 124: return CGVector(dx: step, dy: 0)
        case 125: return CGVector(dx: 0, dy: step)
        case 126: return CGVector(dx: 0, dy: -step)
        default: return nil
        }
    }
}
