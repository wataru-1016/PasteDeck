import AppKit
import PasteCore
import ServiceManagement

/// メニューバーアイコンが示す状態
enum StatusIconState {
    case idle
    case working
    case succeeded
    case failed

    var symbolName: String {
        switch self {
        case .idle: return "doc.on.clipboard"
        case .working: return "sparkles"
        case .succeeded: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

/// メニューバー常駐アイコンとメニュー
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    private let screenshotWatcher: ScreenshotWatcher
    private let screenshotItem = NSMenuItem(title: "スクリーンショットを自動取り込み", action: #selector(toggleScreenshot), keyEquivalent: "")
    private let finderImageItem = NSMenuItem(title: "Finder の画像コピーを画像として取り込み", action: #selector(toggleFinderImage), keyEquivalent: "")
    private let screenshotReason = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let folderSettingsItem = NSMenuItem(title: "ファイルとフォルダの設定を開く…", action: #selector(openFolderSettings), keyEquivalent: "")
    private let panelController: PanelController
    private let shortcutSettings: ShortcutSettingsController
    private let excludedAppsSettings: ExcludedAppsSettingsController
    private let ocrController: OCRController
    private let onToggleTemporaryMode: () -> Void
    private let onToggleEncryption: () -> Void

    /// 一時表示（✓ / ⚠︎）を出しておく時間
    private static let transientIconDuration: TimeInterval = 1.2

    private var baseIconState: StatusIconState = .idle
    private var isTemporaryMode = false
    /// 一時表示を戻す予約。連打したときに前回の予約が後発の表示を消さないよう、
    /// 新しい表示のたびに前の予約を取り消す
    private var transientIconReset: DispatchWorkItem?

    private let showItem = NSMenuItem(title: "履歴を表示", action: #selector(showPanel), keyEquivalent: "")
    private let captureItem = NSMenuItem(
        title: "画面の文字を読み取ってコピー",
        action: #selector(startCapture),
        keyEquivalent: ""
    )
    private let aiPolishItem = NSMenuItem(
        title: "AI 校正（Apple Intelligence）",
        action: #selector(toggleAIPolish),
        keyEquivalent: ""
    )
    private let temporaryModeItem = NSMenuItem(
        title: "シークレットモード",
        action: #selector(toggleTemporaryMode),
        keyEquivalent: ""
    )
    private let pauseItem = NSMenuItem(
        title: "監視を一時停止",
        action: #selector(togglePause),
        keyEquivalent: ""
    )
    private let excludedAppsItem = NSMenuItem(
        title: "除外アプリの設定…",
        action: #selector(openExcludedAppsSettings),
        keyEquivalent: ""
    )
    private let encryptionItem = NSMenuItem(
        title: "履歴を暗号化（AES-256）",
        action: #selector(toggleEncryption),
        keyEquivalent: ""
    )
    private let holdSelectItem = NSMenuItem(title: "片手ホールド選択", action: #selector(toggleHoldSelect), keyEquivalent: "")
    private let doubleCopyItem = NSMenuItem(title: "⌘C 2 回押しで即編集", action: #selector(toggleDoubleCopy), keyEquivalent: "")
    private let loginItem = NSMenuItem(
        title: "ログイン時に起動",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )

    private static let maxItemsChoices: [(title: String, value: Int)] = [
        ("100 件", 100), ("500 件", 500), ("1000 件", 1000), ("無制限", 0),
    ]
    private static let maxAgeChoices: [(title: String, seconds: Int)] = [
        ("24 時間", 86_400), ("1 週間", 604_800), ("1 ヶ月", 2_592_000), ("無期限", 0),
    ]
    private var maxItemsMenuItems: [NSMenuItem] = []
    private var maxAgeMenuItems: [NSMenuItem] = []
    private var outputFormatMenuItems: [NSMenuItem] = []
    private var panelStyleMenuItems: [NSMenuItem] = []
    private var palettePlacementMenuItems: [NSMenuItem] = []

    init(
        store: HistoryStore,
        monitor: ClipboardMonitor,
        screenshotWatcher: ScreenshotWatcher,
        panelController: PanelController,
        shortcutSettings: ShortcutSettingsController,
        excludedAppsSettings: ExcludedAppsSettingsController,
        ocrController: OCRController,
        onToggleTemporaryMode: @escaping () -> Void,
        onToggleEncryption: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.store = store
        self.monitor = monitor
        self.screenshotWatcher = screenshotWatcher
        self.panelController = panelController
        self.shortcutSettings = shortcutSettings
        self.excludedAppsSettings = excludedAppsSettings
        self.ocrController = ocrController
        self.onToggleTemporaryMode = onToggleTemporaryMode
        self.onToggleEncryption = onToggleEncryption
        super.init()

        applyIcon(.idle)
        statusItem.menu = buildMenu()
    }

    // MARK: - アイコンの状態

    func setIconState(_ state: StatusIconState) {
        transientIconReset?.cancel()
        transientIconReset = nil
        switch state {
        case .idle, .working:
            baseIconState = state
            applyIcon(state)
        case .succeeded, .failed:
            // 成否が出た時点で作業は終わっている。戻り先を待機にしておかないと、
            // 直前に保存した .working へ 1.2 秒後に戻り、処理中のまま固まって見える
            baseIconState = .idle
            applyIcon(state)
            let reset = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.applyIcon(self.baseIconState)
                self.transientIconReset = nil
            }
            transientIconReset = reset
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.transientIconDuration, execute: reset)
        }
    }

    func setTemporaryMode(_ enabled: Bool) {
        isTemporaryMode = enabled
        if baseIconState == .idle && transientIconReset == nil {
            applyIcon(.idle)
        }
    }

    private func applyIcon(_ state: StatusIconState) {
        if state == .idle && isTemporaryMode {
            statusItem.button?.image = .secretModeIcon(accessibilityDescription: "PasteDeck（シークレットモード）")
            return
        }
        statusItem.button?.image = NSImage(
            systemSymbolName: state.symbolName,
            accessibilityDescription: isTemporaryMode ? "PasteDeck（シークレットモード）" : "PasteDeck"
        )
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        // 既定の true のままだと、menuWillOpen で設定した isEnabled が表示直前に
        // 上書きされるため、状態は自前で更新する
        menu.autoenablesItems = false

        showItem.target = self
        menu.addItem(showItem)

        captureItem.target = self
        menu.addItem(captureItem)

        menu.addItem(.separator())

        temporaryModeItem.target = self
        menu.addItem(temporaryModeItem)

        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        menu.addItem(buildReadingSettingsMenuItem())
        menu.addItem(buildHistorySettingsMenuItem())
        menu.addItem(buildAppSettingsMenuItem())

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "PasteDeck を終了", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    /// 読み取り結果の作り方に関する設定をまとめる
    private func buildReadingSettingsMenuItem() -> NSMenuItem {
        let settingsMenu = NSMenu()
        settingsMenu.autoenablesItems = false
        settingsMenu.addItem(buildOutputFormatMenuItem())

        aiPolishItem.target = self
        settingsMenu.addItem(aiPolishItem)

        let settingsItem = NSMenuItem(title: "文字読み取り・コピー設定", action: nil, keyEquivalent: "")
        settingsItem.submenu = settingsMenu
        return settingsItem
    }

    /// 履歴の保存と消去に関する設定をまとめる
    private func buildHistorySettingsMenuItem() -> NSMenuItem {
        let settingsMenu = NSMenu()
        settingsMenu.autoenablesItems = false
        settingsMenu.addItem(buildRetentionMenuItem())
        for item in [screenshotItem, finderImageItem, folderSettingsItem] {
            item.target = self
            settingsMenu.addItem(item)
        }
        screenshotReason.isEnabled = false
        settingsMenu.addItem(screenshotReason)

        excludedAppsItem.target = self
        settingsMenu.addItem(excludedAppsItem)

        encryptionItem.target = self
        settingsMenu.addItem(encryptionItem)

        settingsMenu.addItem(.separator())

        let clearItem = NSMenuItem(
            title: "未ピンの履歴を消去…",
            action: #selector(clearHistory),
            keyEquivalent: ""
        )
        clearItem.target = self
        settingsMenu.addItem(clearItem)

        let settingsItem = NSMenuItem(title: "履歴設定", action: nil, keyEquivalent: "")
        settingsItem.submenu = settingsMenu
        return settingsItem
    }

    /// アプリ全体と macOS の権限に関する設定をまとめる
    private func buildAppSettingsMenuItem() -> NSMenuItem {
        let settingsMenu = NSMenu()
        settingsMenu.autoenablesItems = false

        settingsMenu.addItem(buildPanelStyleMenuItem())
        settingsMenu.addItem(buildPalettePlacementMenuItem())

        let shortcutItem = NSMenuItem(
            title: "ショートカットを変更…",
            action: #selector(openShortcutSettings),
            keyEquivalent: ""
        )
        shortcutItem.target = self
        settingsMenu.addItem(shortcutItem)

        loginItem.target = self
        settingsMenu.addItem(loginItem)
        for item in [holdSelectItem, doubleCopyItem] {
            item.target = self
            settingsMenu.addItem(item)
        }
        settingsMenu.addItem(.separator())

        let accessibilityItem = NSMenuItem(
            title: "アクセシビリティ設定を開く…",
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        accessibilityItem.target = self
        settingsMenu.addItem(accessibilityItem)

        let screenRecordingItem = NSMenuItem(
            title: "画面収録の設定を開く…",
            action: #selector(openScreenRecordingSettings),
            keyEquivalent: ""
        )
        screenRecordingItem.target = self
        settingsMenu.addItem(screenRecordingItem)

        let settingsItem = NSMenuItem(title: "アプリ設定", action: nil, keyEquivalent: "")
        settingsItem.submenu = settingsMenu
        return settingsItem
    }

    /// 「出力形式」サブメニュー。tag には `OutputFormat.allCases` の位置を入れる
    private func buildOutputFormatMenuItem() -> NSMenuItem {
        let formatMenu = NSMenu()
        formatMenu.autoenablesItems = false
        outputFormatMenuItems = OutputFormat.allCases.enumerated().map { index, format in
            let item = NSMenuItem(
                title: Self.title(for: format),
                action: #selector(selectOutputFormat(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            formatMenu.addItem(item)
            return item
        }

        let formatItem = NSMenuItem(title: "出力形式", action: nil, keyEquivalent: "")
        formatItem.submenu = formatMenu
        return formatItem
    }

    /// 「表示スタイル」サブメニュー。tag には `PanelStyle.allCases` の位置を入れる
    private func buildPanelStyleMenuItem() -> NSMenuItem {
        let styleMenu = NSMenu()
        styleMenu.autoenablesItems = false
        panelStyleMenuItems = PanelStyle.allCases.enumerated().map { index, style in
            let item = NSMenuItem(
                title: style.title,
                action: #selector(selectPanelStyle(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            styleMenu.addItem(item)
            return item
        }

        let styleItem = NSMenuItem(title: "表示スタイル", action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        return styleItem
    }

    /// 「パレットの位置」サブメニュー（コマンドパレットとコンパクトパレットに効く）。tag には `PalettePlacement.allCases` の位置を入れる
    private func buildPalettePlacementMenuItem() -> NSMenuItem {
        let placementMenu = NSMenu()
        placementMenu.autoenablesItems = false
        palettePlacementMenuItems = PalettePlacement.allCases.enumerated().map { index, placement in
            let item = NSMenuItem(
                title: placement.title,
                action: #selector(selectPalettePlacement(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            placementMenu.addItem(item)
            return item
        }

        let placementItem = NSMenuItem(title: "パレットの位置", action: nil, keyEquivalent: "")
        placementItem.submenu = placementMenu
        return placementItem
    }

    private static func title(for format: OutputFormat) -> String {
        switch format {
        case .text: return "テキスト"
        case .markdown: return "Markdown"
        }
    }

    /// 「履歴の保持」サブメニュー（件数上限と保持期間のプリセット選択）
    private func buildRetentionMenuItem() -> NSMenuItem {
        let retentionMenu = NSMenu()

        retentionMenu.addItem(Self.sectionHeader("件数上限"))
        maxItemsMenuItems = Self.maxItemsChoices.map { choice in
            let item = NSMenuItem(title: choice.title, action: #selector(selectMaxItems(_:)), keyEquivalent: "")
            item.target = self
            item.tag = choice.value
            retentionMenu.addItem(item)
            return item
        }

        retentionMenu.addItem(.separator())
        retentionMenu.addItem(Self.sectionHeader("保持期間"))
        maxAgeMenuItems = Self.maxAgeChoices.map { choice in
            let item = NSMenuItem(title: choice.title, action: #selector(selectMaxAge(_:)), keyEquivalent: "")
            item.target = self
            item.tag = choice.seconds
            retentionMenu.addItem(item)
            return item
        }

        let retentionItem = NSMenuItem(title: "履歴の保持", action: nil, keyEquivalent: "")
        retentionItem.submenu = retentionMenu
        return retentionItem
    }

    private static func sectionHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        screenshotWatcher.refresh()
        screenshotItem.state = ScreenshotPreferences.screenshotCaptureEnabled ? .on : .off
        finderImageItem.state = ScreenshotPreferences.finderImageImportEnabled ? .on : .off
        folderSettingsItem.isEnabled = false
        switch screenshotWatcher.state {
        case .disabled, .watching: screenshotReason.title = ""
        case .targetIsNotFile(let target): screenshotReason.title = "保存先がファイルではありません（\(target)）"
        case .folderMissing(let url): screenshotReason.title = "保存先が見つかりません: \(url.path)"
        case .permissionDenied(let url):
            screenshotReason.title = "アクセスが許可されていません: \(url.path)"
            folderSettingsItem.isEnabled = true
        }
        screenshotReason.isHidden = screenshotReason.title.isEmpty
        updateShortcutLabels()
        updateOCRItems()
        temporaryModeItem.state = store.isTemporaryMode ? .on : .off
        pauseItem.state = monitor.isPaused ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        holdSelectItem.state = QuickPastePreferences.loadHoldSelectEnabled() ? .on : .off
        doubleCopyItem.state = QuickPastePreferences.loadDoubleCopyEditEnabled() ? .on : .off
        let panelStyle = PanelStylePreferences.load()
        for (index, item) in panelStyleMenuItems.enumerated() {
            item.state = PanelStyle.allCases[index] == panelStyle ? .on : .off
        }
        let palettePlacement = PalettePlacementPreferences.load()
        for (index, item) in palettePlacementMenuItems.enumerated() {
            item.state = PalettePlacement.allCases[index] == palettePlacement ? .on : .off
        }

        let excludedCount = excludedAppsSettings.currentCount
        excludedAppsItem.title = excludedCount > 0
            ? "除外アプリの設定…（\(excludedCount) 件）"
            : "除外アプリの設定…"

        encryptionItem.state = store.persistence.isEncrypted ? .on : .off
        if store.isTemporaryMode {
            encryptionItem.title = "履歴を暗号化（シークレットモード中は変更できません）"
            encryptionItem.isEnabled = false
        } else {
            encryptionItem.title = "履歴を暗号化（AES-256）"
            encryptionItem.isEnabled = true
        }

        let policy = store.policy
        for item in maxItemsMenuItems {
            item.state = (policy.maxItems ?? 0) == item.tag ? .on : .off
        }
        for item in maxAgeMenuItems {
            item.state = Int(policy.maxAge ?? 0) == item.tag ? .on : .off
        }
    }

    /// 各項目に現在のショートカットを添える。
    /// `NSMenuItem` は特殊キーごとに固有の文字を求めるため、表せない組み合わせのときは
    /// 何も出さない（実際の発火は Carbon 側が担うため、表示だけの問題に留まる）
    private func updateShortcutLabels() {
        apply(.panel, to: showItem)
        apply(.ocr, to: captureItem)
        apply(.temporaryMode, to: temporaryModeItem)
    }

    /// 登録できていないキーは表記しない。他アプリに取られたままの表記を出すと、
    /// 押しても効かないキーを案内することになる
    private func apply(_ action: HotkeyAction, to item: NSMenuItem) {
        guard shortcutSettings.isRegistered(action) else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
            return
        }
        let shortcut = shortcutSettings.shortcut(for: action)
        item.keyEquivalent = shortcut.menuKeyEquivalent ?? ""
        item.keyEquivalentModifierMask = Self.menuModifierMask(shortcut.modifiers)
    }

    /// 出力形式・AI 校正の状態を引き直す
    private func updateOCRItems() {
        let format = OCRPreferences.loadOutputFormat()
        for (index, item) in outputFormatMenuItems.enumerated() {
            item.state = OutputFormat.allCases[index] == format ? .on : .off
        }

        // 起動時にアラートを出す代わりに、使えない理由を項目名に載せて無効化する
        if let reason = AIPolisher.unavailableReason {
            aiPolishItem.title = "AI 校正（\(reason)）"
            aiPolishItem.isEnabled = false
            aiPolishItem.state = .off
        } else {
            aiPolishItem.title = "AI 校正（Apple Intelligence）"
            aiPolishItem.isEnabled = true
            aiPolishItem.state = OCRPreferences.loadAIPolishEnabled() ? .on : .off
        }

        // 読み取り中は再実行させない。押せてしまうと OCRController 側の排他に
        // 弾かれてビープが鳴るだけで、なぜ効かないのかが分からない
        captureItem.isEnabled = !ocrController.isWorking
    }

    private static func menuModifierMask(_ modifiers: HotkeyShortcut.Modifiers) -> NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { mask.insert(.command) }
        if modifiers.contains(.shift) { mask.insert(.shift) }
        if modifiers.contains(.option) { mask.insert(.option) }
        if modifiers.contains(.control) { mask.insert(.control) }
        return mask
    }

    @objc private func openShortcutSettings() {
        shortcutSettings.show()
    }

    @objc private func openExcludedAppsSettings() {
        excludedAppsSettings.show()
    }

    @objc private func toggleTemporaryMode() {
        onToggleTemporaryMode()
    }

    @objc private func toggleEncryption() {
        onToggleEncryption()
    }

    @objc private func selectMaxItems(_ sender: NSMenuItem) {
        var policy = store.policy
        policy.maxItems = sender.tag == 0 ? nil : sender.tag
        RetentionPreferences.save(policy)
        store.updatePolicy(policy)
    }

    @objc private func selectMaxAge(_ sender: NSMenuItem) {
        var policy = store.policy
        policy.maxAge = sender.tag == 0 ? nil : TimeInterval(sender.tag)
        RetentionPreferences.save(policy)
        store.updatePolicy(policy)
    }

    @objc private func showPanel() {
        panelController.toggle()
    }

    @objc private func toggleScreenshot() {
        ScreenshotPreferences.screenshotCaptureEnabled.toggle()
        screenshotWatcher.refresh()
    }

    @objc private func toggleFinderImage() {
        ScreenshotPreferences.finderImageImportEnabled.toggle()
        monitor.isFinderImageImportEnabled = ScreenshotPreferences.finderImageImportEnabled
    }

    @objc private func openFolderSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func togglePause() {
        monitor.isPaused.toggle()
    }

    @objc private func clearHistory() {
        let count = store.unpinnedCount
        guard count > 0 else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = store.isTemporaryMode ? "シークレット履歴を消去しますか？" : "履歴を消去しますか？"
        alert.informativeText = store.isTemporaryMode
            ? "シークレット履歴のうちピン留めされていない \(count) 件を削除します。この操作は取り消せません。"
            : "ピン留めされていない \(count) 件の履歴を削除します。この操作は取り消せません。"
        alert.addButton(withTitle: "消去")
        alert.addButton(withTitle: "キャンセル")
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearUnpinned()
        }
    }

    @objc private func toggleHoldSelect() {
        QuickPastePreferences.save(holdSelectEnabled: !QuickPastePreferences.loadHoldSelectEnabled())
    }

    @objc private func toggleDoubleCopy() {
        let enabled = !QuickPastePreferences.loadDoubleCopyEditEnabled()
        QuickPastePreferences.save(doubleCopyEditEnabled: enabled)
        monitor.isDoubleCopyEditEnabled = enabled
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "ログイン時の起動を設定できませんでした"
            alert.informativeText = """
            .app としてビルドしたものを安定した場所（/Applications など）から起動している必要があります。
            詳細: \(error.localizedDescription)
            """
            alert.runModal()
        }
    }

    @objc private func startCapture() {
        ocrController.capture()
    }

    @objc private func selectOutputFormat(_ sender: NSMenuItem) {
        guard OutputFormat.allCases.indices.contains(sender.tag) else { return }
        OCRPreferences.save(outputFormat: OutputFormat.allCases[sender.tag])
    }

    /// 開いているパネルの見た目はそのままにし、次に開くときから新しいスタイルにする
    /// （`PanelController.show()` が開くたびに設定を読む）
    @objc private func selectPanelStyle(_ sender: NSMenuItem) {
        guard PanelStyle.allCases.indices.contains(sender.tag) else { return }
        PanelStylePreferences.save(PanelStyle.allCases[sender.tag])
    }

    /// 次にパネルを開くときから効く（`PanelController.show()` が開くたびに設定を読む）
    @objc private func selectPalettePlacement(_ sender: NSMenuItem) {
        guard PalettePlacement.allCases.indices.contains(sender.tag) else { return }
        PalettePlacementPreferences.save(PalettePlacement.allCases[sender.tag])
    }

    @objc private func toggleAIPolish() {
        OCRPreferences.save(aiPolishEnabled: !OCRPreferences.loadAIPolishEnabled())
    }

    @objc private func openAccessibilitySettings() {
        PasteService.openAccessibilitySettings()
    }

    @objc private func openScreenRecordingSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
