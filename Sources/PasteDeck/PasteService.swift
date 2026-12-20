import AppKit
import ApplicationServices
import PasteCore

/// 選択されたアイテムをクリップボードへ書き戻し、前面アプリに ⌘V を送出して貼り付ける。
/// キーストローク送出にはアクセシビリティ権限が必要。
final class PasteService {
    private static let keystrokeDelay: TimeInterval = 0.12
    private static let vKeyCode: CGKeyCode = 9  // kVK_ANSI_V
    /// 押されたままの修飾キーが離れるのを待つ上限。超えたら諦めて送出する
    private static let modifierReleaseTimeout: TimeInterval = 0.4
    private static let modifierPollInterval: TimeInterval = 0.02
    /// 合成 ⌘V に混ざると困る修飾キー。⌘ 自身は送出したいので含めない
    private static let conflictingModifiers: NSEvent.ModifierFlags = [.shift, .option, .control]

    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    private var didShowAccessibilityHint = false
    private var pasteToken = UUID()

    init(store: HistoryStore, monitor: ClipboardMonitor) {
        self.store = store
        self.monitor = monitor
    }

    func copy(_ item: ClipboardItem, alternate: Bool) {
        pasteToken = UUID()
        writeToPasteboard(item, alternate: alternate)
        monitor.ignoreNextChange()
        store.moveToFront(item.id)
    }

    func paste(_ item: ClipboardItem, alternate: Bool) {
        copy(item, alternate: alternate)
        guard ensureAccessibilityPermission() else { return }
        let token = pasteToken
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keystrokeDelay) { [weak self] in
            guard self?.pasteToken == token else { return }
            Self.postCommandV(isValid: { [weak self] in self?.pasteToken == token })
        }
    }

    @discardableResult
    func copyMultiple(_ items: [ClipboardItem], alternate: Bool) -> Bool {
        pasteToken = UUID()
        guard let plan = MultiPasteRules.plan(for: items) else { return false }
        switch plan {
        case .single:
            copy(items[0], alternate: alternate)
            return true
        case .sequential:
            return false
        case .joinedText:
            let texts = items.map { item in
                store.flavors(for: item.id)?[CaptureRules.plainTextType]
                    .flatMap { String(data: $0, encoding: .utf8) } ?? item.preview
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(MultiPasteRules.joinTexts(texts), forType: .string)
        case .fileGroup:
            var urls: [URL] = []
            for item in items {
                if item.kind == .fileList {
                    urls += FileLinkRules.existing((item.fileURLs ?? []).compactMap { URL(string: $0) })
                } else if let png = store.flavors(for: item.id)?[CaptureRules.pngType],
                          let url = ImageFileExporter.write(png: png, item: item) {
                    urls.append(url)
                }
            }
            let unique = MultiPasteRules.deduplicatedURLStrings(urls.map(\.absoluteString)).compactMap(URL.init(string:))
            guard !unique.isEmpty else { return false }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects(unique as [NSURL])
        }
        monitor.ignoreNextChange()
        for id in MultiPasteRules.moveToFrontOrder(for: items.map(\.id)) { store.moveToFront(id) }
        return true
    }

    func pasteMultiple(_ items: [ClipboardItem], alternate: Bool) {
        pasteToken = UUID()
        guard let plan = MultiPasteRules.plan(for: items) else { return }
        switch plan {
        case .single:
            paste(items[0], alternate: alternate)
        case .joinedText, .fileGroup:
            guard copyMultiple(items, alternate: alternate), ensureAccessibilityPermission() else { return }
            let token = pasteToken
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.keystrokeDelay) { [weak self] in
                guard self?.pasteToken == token else { return }
                Self.postCommandV(isValid: { [weak self] in self?.pasteToken == token })
            }
        case .sequential:
            guard ensureAccessibilityPermission(sequential: true) else { return }
            let token = pasteToken
            for id in MultiPasteRules.moveToFrontOrder(for: items.map(\.id)) { store.moveToFront(id) }
            func step(_ index: Int) {
                guard pasteToken == token, items.indices.contains(index) else { return }
                writeToPasteboard(items[index], alternate: alternate)
                monitor.ignoreNextChange()
                Self.postCommandV(isValid: { [weak self] in self?.pasteToken == token }) { [weak self] in
                    guard self?.pasteToken == token else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + MultiPasteRules.sequentialPasteInterval) {
                        step(index + 1)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.keystrokeDelay) { step(0) }
        }
    }

    /// 書き込む内容を確定してから clearContents する。
    /// 「消去したのに何も書き込まない」状態を作らないため、全分岐が必ず書き込みで終わる
    private func writeToPasteboard(_ item: ClipboardItem, alternate: Bool) {
        let pasteboard = NSPasteboard.general

        if item.kind == .fileList, let urls = item.fileURLs?.compactMap({ URL(string: $0) }) {
            // 元ファイルは PasteDeck の外で移動・削除されうる。消えたものを混ぜると
            // 貼り先が一式まるごと受け取れないことがあるため、まだ在るものだけ渡す。
            // 全部消えていたらこの下へ落ちて、せめてファイル名を文字として渡す
            // （カード側にも「元ファイルが見つかりません」を出している）
            let existing = FileLinkRules.existing(urls)
            if !existing.isEmpty {
                pasteboard.clearContents()
                pasteboard.writeObjects(existing as [NSURL])
                return
            }
        }

        let flavors = store.flavors(for: item.id) ?? [:]

        // ⇧Enter の貼り方。用意できなかったときは黙って通常の貼り付けへ落とす。
        // 「押したのに何も起きない」より、いつもどおり貼れたほうが立て直しやすい
        if alternate {
            switch PasteRules.alternatePaste(for: item.kind) {
            case .plainText:
                if let data = flavors[CaptureRules.plainTextType],
                   let text = String(data: data, encoding: .utf8) {
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    return
                }
            case .file:
                if let png = flavors[CaptureRules.pngType],
                   let url = ImageFileExporter.write(png: png, item: item) {
                    pasteboard.clearContents()
                    pasteboard.writeObjects([url as NSURL])
                    return
                }
            }
        }

        if item.kind == .image, let png = flavors[CaptureRules.pngType],
           let rawURL = flavors["public.file-url"] {
            let url = String(data: rawURL, encoding: .utf8).flatMap(URL.init(string:))
            let existing = url.map { FileLinkRules.existing([$0]) } ?? []
            let pasteItem = NSPasteboardItem()
            pasteItem.setData(png, forType: .png)
            if let url = existing.first {
                pasteItem.setString(url.absoluteString, forType: .fileURL)
            }
            pasteboard.clearContents()
            pasteboard.writeObjects([pasteItem])
            return
        }

        if !flavors.isEmpty {
            pasteboard.clearContents()
            for (type, data) in flavors {
                pasteboard.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return
        }

        pasteboard.clearContents()
        pasteboard.setString(item.preview, forType: .string)
    }

    /// 権限が無いときの案内。
    ///
    /// macOS 自身の許可ダイアログ（`kAXTrustedCheckOptionPrompt`）はここでは要求しない。
    /// 要求すると自前の案内と同時に 2 枚重なってしまう。かといってシステム側だけに任せる
    /// こともできず、あれは 1 つのアプリに対して一度しか表示されないため、閉じられたあとは
    /// 何の反応もないまま貼り付けに失敗し続けることになる。案内は自前のものに一本化し、
    /// システムへの要求は「システム設定を開く」を押したときだけ行う
    private func ensureAccessibilityPermission(sequential: Bool = false) -> Bool {
        if AXIsProcessTrusted() { return true }

        if !didShowAccessibilityHint {
            didShowAccessibilityHint = true
            showAccessibilityHint(sequential: sequential)
        }
        return false
    }

    private func showAccessibilityHint(sequential: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "自動貼り付けにはアクセシビリティ権限が必要です"
        if sequential {
            alert.informativeText = "複数の種別を順番に貼り付けるにはアクセシビリティ権限が必要です。システム設定の「プライバシーとセキュリティ > アクセシビリティ」で PasteDeck を許可してください。"
        } else {
            alert.informativeText = """
            選んだ内容はすでにクリップボードにコピーされているため、⌘V で貼り付けられます。
            Enter だけで自動貼り付けするには、システム設定の「プライバシーとセキュリティ > アクセシビリティ」で PasteDeck を許可してください。
            """
        }
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "あとで")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Self.requestAccessibilityRegistration()
        Self.openAccessibilitySettings()
    }

    /// アクセシビリティの一覧に PasteDeck の項目を作らせる。
    /// 項目が無いと ＋ ボタンからアプリを探して追加することになるため、設定を開く前に要求する。
    /// この要求で macOS がダイアログを出すのは一度きりで、しかもユーザーが
    /// 「システム設定を開く」を押した結果なので、貼り付け操作の最中に警告が重なることはない
    private static func requestAccessibilityRegistration() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    /// 前面アプリへ ⌘V を送る。
    ///
    /// 押されたままの物理修飾キーは合成イベントに混ざる。⇧Enter で貼り付けた直後は
    /// ⇧ が残っていることがあり、そのまま送ると前面アプリには ⇧⌘V が届く。
    /// これは PasteDeck 自身のグローバルホットキーでもあるため、貼り付けの代わりに
    /// パネルが開き直ってしまう（⌥ でも「⌥⌘V が届く」同じ問題が起きる）。
    /// 離されるのを短い時間だけ待ち、待ちきれなければそのまま送出する
    private static func postCommandV(waited: TimeInterval = 0, isValid: @escaping () -> Bool = { true }, completion: (() -> Void)? = nil) {
        guard isValid() else { return }
        let isBlocked = !NSEvent.modifierFlags.intersection(conflictingModifiers).isEmpty
        if isBlocked, waited < modifierReleaseTimeout {
            DispatchQueue.main.asyncAfter(deadline: .now() + modifierPollInterval) {
                postCommandV(waited: waited + modifierPollInterval, isValid: isValid, completion: completion)
            }
            return
        }

        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
        completion?()
    }
}
