import AppKit
import Combine
import PasteCore
import ServiceManagement

/// 設定の今の値と、値を変える操作をまとめる。メニューと設定ウィンドウの両方がここを通る。
///
/// 値は操作のたびに `reload()` で読み直す。確認ダイアログでのキャンセルや登録の失敗で
/// 変わらないことがあるため、画面側で先に書き換えない
final class SettingsModel: ObservableObject {
    struct Choice: Identifiable {
        let title: String
        /// 0 は「無制限 / 無期限」
        let value: Int
        var id: Int { value }
    }

    static let maxItemsChoices = [
        Choice(title: "100 件", value: 100),
        Choice(title: "500 件", value: 500),
        Choice(title: "1000 件", value: 1000),
        Choice(title: "無制限", value: 0),
    ]
    static let maxAgeChoices = [
        Choice(title: "24 時間", value: 86_400),
        Choice(title: "1 週間", value: 604_800),
        Choice(title: "1 ヶ月", value: 2_592_000),
        Choice(title: "無期限", value: 0),
    ]

    @Published private(set) var launchesAtLogin = false
    @Published private(set) var panelStyle = PanelStylePreferences.defaultStyle
    @Published private(set) var palettePlacement = PalettePlacementPreferences.defaultPlacement
    @Published private(set) var paletteSize = PaletteSizePreferences.defaultSize
    @Published private(set) var isHoldSelectEnabled = true
    @Published private(set) var isDoubleCopyEditEnabled = true
    @Published private(set) var outputFormat = OutputFormat.text
    @Published private(set) var isAIPolishEnabled = false
    /// AI 校正を使えない理由。使えるときは nil
    @Published private(set) var aiPolishUnavailableReason: String?
    @Published private(set) var maxItems = 0
    @Published private(set) var maxAgeSeconds = 0
    @Published private(set) var isScreenshotCaptureEnabled = true
    @Published private(set) var isFinderImageImportEnabled = true
    /// スクリーンショットを取り込めない理由。取り込めるときと無効のときは nil
    @Published private(set) var screenshotIssue: String?
    @Published private(set) var isScreenshotFolderAccessDenied = false
    @Published private(set) var isEncrypted = false
    @Published private(set) var isTemporaryMode = false
    @Published private(set) var unpinnedCount = 0
    @Published private(set) var isAccessibilityTrusted = false
    @Published private(set) var isScreenRecordingAllowed = false

    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    private let screenshotWatcher: ScreenshotWatcher
    private let onToggleEncryption: () -> Void
    private var storeObservation: AnyCancellable?

    init(
        store: HistoryStore,
        monitor: ClipboardMonitor,
        screenshotWatcher: ScreenshotWatcher,
        onToggleEncryption: @escaping () -> Void
    ) {
        self.store = store
        self.monitor = monitor
        self.screenshotWatcher = screenshotWatcher
        self.onToggleEncryption = onToggleEncryption
        reload()

        // 新しいコピーやホットキーでのシークレットモードの切り替えは、設定の操作を通らない。
        // @Published は値が変わる前に知らせるので、変わったあとの値を次の回で読む
        storeObservation = store.$items.map { _ in () }
            .merge(with: store.$isTemporaryMode.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.reloadHistoryState() }
    }

    /// 保存済みの設定と macOS の状態を読み直す。権限の確認は、許可を求めるダイアログを出さない API だけを使う
    func reload() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        panelStyle = PanelStylePreferences.load()
        palettePlacement = PalettePlacementPreferences.load()
        paletteSize = PaletteSizePreferences.load()
        isHoldSelectEnabled = QuickPastePreferences.loadHoldSelectEnabled()
        isDoubleCopyEditEnabled = QuickPastePreferences.loadDoubleCopyEditEnabled()
        outputFormat = OCRPreferences.loadOutputFormat()
        aiPolishUnavailableReason = AIPolisher.unavailableReason
        isAIPolishEnabled = aiPolishUnavailableReason == nil && OCRPreferences.loadAIPolishEnabled()

        let policy = store.policy
        maxItems = policy.maxItems ?? 0
        maxAgeSeconds = Int(policy.maxAge ?? 0)

        screenshotWatcher.refresh()
        isScreenshotCaptureEnabled = ScreenshotPreferences.screenshotCaptureEnabled
        isFinderImageImportEnabled = ScreenshotPreferences.finderImageImportEnabled
        isScreenshotFolderAccessDenied = false
        switch screenshotWatcher.state {
        case .disabled, .watching:
            screenshotIssue = nil
        case .targetIsNotFile(let target):
            screenshotIssue = ScreenshotRules.isClipboardTarget(target)
                ? nil
                : "保存先がファイルではありません（\(target)）"
        case .folderMissing(let url):
            screenshotIssue = "保存先が見つかりません: \(url.path)"
        case .permissionDenied(let url):
            screenshotIssue = "アクセスが許可されていません: \(url.path)"
            isScreenshotFolderAccessDenied = true
        }

        reloadHistoryState()
        isAccessibilityTrusted = AXIsProcessTrusted()
        isScreenRecordingAllowed = CGPreflightScreenCaptureAccess()
    }

    /// 履歴の中身で決まる値だけを読み直す。変わっていない値は代入しない（コピーのたびに画面を描き直さないため）
    private func reloadHistoryState() {
        let encrypted = store.persistence.isEncrypted
        if isEncrypted != encrypted { isEncrypted = encrypted }
        if isTemporaryMode != store.isTemporaryMode { isTemporaryMode = store.isTemporaryMode }
        let count = store.unpinnedCount
        if unpinnedCount != count { unpinnedCount = count }
    }

    // MARK: - 一般

    func setLaunchesAtLogin(_ enabled: Bool) {
        defer { reload() }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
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

    // MARK: - 表示

    /// 開いているパネルの見た目はそのままにし、次に開くときから新しいスタイルにする
    /// （`PanelController.show()` が開くたびに設定を読む）
    func setPanelStyle(_ style: PanelStyle) {
        PanelStylePreferences.save(style)
        reload()
    }

    /// 次にパネルを開くときから効く（`PanelController.show()` が開くたびに設定を読む）
    func setPalettePlacement(_ placement: PalettePlacement) {
        PalettePlacementPreferences.save(placement)
        reload()
    }

    /// 次にパネルを開くときから効く（`PanelController.showPalette()` が開くたびに設定を読む）
    func setPaletteSize(_ size: PaletteSize) {
        PaletteSizePreferences.save(size)
        reload()
    }

    // MARK: - 操作

    func setHoldSelectEnabled(_ enabled: Bool) {
        QuickPastePreferences.save(holdSelectEnabled: enabled)
        reload()
    }

    func setDoubleCopyEditEnabled(_ enabled: Bool) {
        QuickPastePreferences.save(doubleCopyEditEnabled: enabled)
        monitor.isDoubleCopyEditEnabled = enabled
        reload()
    }

    // MARK: - 文字読み取り

    func setOutputFormat(_ format: OutputFormat) {
        OCRPreferences.save(outputFormat: format)
        reload()
    }

    func setAIPolishEnabled(_ enabled: Bool) {
        guard AIPolisher.unavailableReason == nil else { return }
        OCRPreferences.save(aiPolishEnabled: enabled)
        reload()
    }

    // MARK: - 履歴

    func setMaxItems(_ value: Int) {
        var policy = store.policy
        policy.maxItems = value == 0 ? nil : value
        apply(policy)
    }

    func setMaxAgeSeconds(_ value: Int) {
        var policy = store.policy
        policy.maxAge = value == 0 ? nil : TimeInterval(value)
        apply(policy)
    }

    private func apply(_ policy: RetentionPolicy) {
        RetentionPreferences.save(policy)
        store.updatePolicy(policy)
        reload()
    }

    func setScreenshotCaptureEnabled(_ enabled: Bool) {
        ScreenshotPreferences.screenshotCaptureEnabled = enabled
        // 監視の開始と保存先の確認は reload() の中の refresh() が行う
        reload()
    }

    func setFinderImageImportEnabled(_ enabled: Bool) {
        ScreenshotPreferences.finderImageImportEnabled = enabled
        monitor.isFinderImageImportEnabled = enabled
        reload()
    }

    /// ピン留めしていない履歴を、確認を取ってから消す
    func clearUnpinnedHistory() {
        defer { reload() }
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

    // MARK: - プライバシー

    /// 暗号化を切り替える。オフにするときは確認ダイアログが出て、キャンセルされると変わらない
    func toggleEncryption() {
        onToggleEncryption()
        reload()
    }

    // MARK: - 権限

    func openAccessibilitySettings() {
        PasteService.openAccessibilitySettings()
    }

    func openScreenRecordingSettings() {
        Self.openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func openFolderSettings() {
        Self.openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
    }

    private static func openSystemSettings(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}

extension OutputFormat {
    var title: String {
        switch self {
        case .text: return "テキスト"
        case .markdown: return "Markdown"
        }
    }
}
