import AppKit
import PasteCore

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
    private let panelController: PanelController
    private let shortcutSettings: ShortcutSettingsController
    private let settingsWindow: SettingsWindowController
    private let ocrController: OCRController
    private let onToggleTemporaryMode: () -> Void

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
    private var outputFormatMenuItems: [NSMenuItem] = []
    private var panelStyleMenuItems: [NSMenuItem] = []
    private var palettePlacementItem = NSMenuItem()
    private var palettePlacementMenuItems: [NSMenuItem] = []

    init(
        store: HistoryStore,
        monitor: ClipboardMonitor,
        panelController: PanelController,
        shortcutSettings: ShortcutSettingsController,
        settingsWindow: SettingsWindowController,
        ocrController: OCRController,
        onToggleTemporaryMode: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.store = store
        self.monitor = monitor
        self.panelController = panelController
        self.shortcutSettings = shortcutSettings
        self.settingsWindow = settingsWindow
        self.ocrController = ocrController
        self.onToggleTemporaryMode = onToggleTemporaryMode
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

        // その場で切り替えたい 2 つだけをメニューに置く。残りの設定は設定ウィンドウにまとめる
        menu.addItem(buildPanelStyleMenuItem())
        menu.addItem(buildPalettePlacementMenuItem())
        menu.addItem(buildOutputFormatMenuItem())

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "PasteDeck を終了", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    /// 「文字読み取りの出力形式」サブメニュー。tag には `OutputFormat.allCases` の位置を入れる
    private func buildOutputFormatMenuItem() -> NSMenuItem {
        let formatMenu = NSMenu()
        formatMenu.autoenablesItems = false
        outputFormatMenuItems = OutputFormat.allCases.enumerated().map { index, format in
            let item = NSMenuItem(
                title: format.title,
                action: #selector(selectOutputFormat(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            formatMenu.addItem(item)
            return item
        }

        let formatItem = NSMenuItem(title: "文字読み取りの出力形式", action: nil, keyEquivalent: "")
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

    /// 「パレットの位置」サブメニュー。tag には `PalettePlacement.allCases` の位置を入れる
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

        palettePlacementItem = NSMenuItem(title: "パレットの位置", action: nil, keyEquivalent: "")
        palettePlacementItem.submenu = placementMenu
        return palettePlacementItem
    }

    func menuWillOpen(_ menu: NSMenu) {
        // スクリーンショットの保存先の変更を拾い直し、開いている設定ウィンドウの表示も合わせる
        settingsWindow.model.reload()
        updateShortcutLabels()
        updateOCRItems()
        temporaryModeItem.state = store.isTemporaryMode ? .on : .off
        pauseItem.state = monitor.isPaused ? .on : .off
        let panelStyle = PanelStylePreferences.load()
        for (index, item) in panelStyleMenuItems.enumerated() {
            item.state = PanelStyle.allCases[index] == panelStyle ? .on : .off
        }
        // 下端バーは位置を選べないので、設定ウィンドウと同じく選べなくする
        palettePlacementItem.isEnabled = panelStyle.supportsCursorPlacement
        let palettePlacement = PalettePlacementPreferences.load()
        for (index, item) in palettePlacementMenuItems.enumerated() {
            item.state = PalettePlacement.allCases[index] == palettePlacement ? .on : .off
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

    /// 出力形式の状態を引き直す
    private func updateOCRItems() {
        let format = OCRPreferences.loadOutputFormat()
        for (index, item) in outputFormatMenuItems.enumerated() {
            item.state = OutputFormat.allCases[index] == format ? .on : .off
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

    @objc private func openSettings() {
        settingsWindow.show()
    }

    @objc private func toggleTemporaryMode() {
        onToggleTemporaryMode()
    }

    @objc private func showPanel() {
        panelController.toggle()
    }

    @objc private func togglePause() {
        monitor.isPaused.toggle()
    }

    @objc private func startCapture() {
        ocrController.capture()
    }

    @objc private func selectOutputFormat(_ sender: NSMenuItem) {
        guard OutputFormat.allCases.indices.contains(sender.tag) else { return }
        settingsWindow.model.setOutputFormat(OutputFormat.allCases[sender.tag])
    }

    @objc private func selectPanelStyle(_ sender: NSMenuItem) {
        guard PanelStyle.allCases.indices.contains(sender.tag) else { return }
        settingsWindow.model.setPanelStyle(PanelStyle.allCases[sender.tag])
    }

    @objc private func selectPalettePlacement(_ sender: NSMenuItem) {
        guard PalettePlacement.allCases.indices.contains(sender.tag) else { return }
        settingsWindow.model.setPalettePlacement(PalettePlacement.allCases[sender.tag])
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
