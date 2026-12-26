import AppKit
import PasteCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: HistoryStore!
    private var monitor: ClipboardMonitor!
    private var screenshotWatcher: ScreenshotWatcher!
    private var pasteService: PasteService!
    private var hotkeyManager: HotkeyManager!
    private var shortcutSettings: ShortcutSettingsController!
    private var excludedAppsSettings: ExcludedAppsSettingsController!
    private var settingsWindow: SettingsWindowController!
    private var statusBarController: StatusBarController!
    private var panelController: PanelController!
    private var ocrController: OCRController!
    private var imageSearchIndexer: ImageSearchIndexer!
    private var activityToken: NSObjectProtocol?
    private var retentionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 検索欄での ⌘A・⌘C・⌘X・⌘V・⌘Z と、⌘,・⌘Q を効かせるために必要（詳細は MainMenu）
        NSApp.mainMenu = MainMenu.make(settingsTarget: self, settingsAction: #selector(openSettings))

        guard let persistence = makeInitialPersistence() else {
            NSApp.terminate(nil)
            return
        }

        store = HistoryStore(persistence: persistence, policy: RetentionPreferences.load())
        imageSearchIndexer = ImageSearchIndexer(store: store)
        imageSearchIndexer.start()
        monitor = ClipboardMonitor(store: store)
        screenshotWatcher = ScreenshotWatcher(store: store, monitor: monitor)
        monitor.onPauseChanged = { [weak self] wasPaused in
            guard let self else { return }
            self.screenshotWatcher.pauseChanged(wasPaused: wasPaused)
            self.statusBarController?.setPaused(self.monitor.isPaused)
            self.panelController?.viewModel.setMonitoringPaused(self.monitor.isPaused)
        }
        screenshotWatcher.refresh()
        let excludedApps = ExcludedAppPreferences.load()
        monitor.updateExcludedApps(excludedApps)
        pasteService = PasteService(store: store, monitor: monitor)

        let viewModel = PanelViewModel(store: store)
        viewModel.imageEditor.onCopyExportedImage = { [weak self] url in
            guard let self else { return false }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let copied = pasteboard.writeObjects([url as NSURL])
            if copied { self.monitor.ignoreNextChange() }
            return copied
        }
        panelController = PanelController(viewModel: viewModel)
        monitor.isDoubleCopyEditEnabled = QuickPastePreferences.loadDoubleCopyEditEnabled()
        monitor.canTriggerDoubleCopyEdit = { [weak self] in
            guard let self else { return false }
            return !self.panelController.isShown && !NSApp.isActive
        }
        monitor.onDoubleCopyDetected = { [weak self] id in
            self?.panelController.showAndEdit(itemID: id)
        }
        viewModel.onQuickEditSaved = { [weak self] item in
            guard let self else { return }
            self.panelController.hide { [weak self] in
                self?.pasteService.copy(item, alternate: false)
            }
        }
        viewModel.onQuickEditDismissed = { [weak self] in self?.panelController.hide() }
        panelController.onPaste = { [weak self] item, alternate in
            self?.pasteService.paste(item, alternate: alternate)
        }

        panelController.onCopy = { [weak self] item, alternate in
            self?.pasteService.copy(item, alternate: alternate)
        }
        panelController.onPasteMultiple = { [weak self] items, alternate in
            self?.pasteService.pasteMultiple(items, alternate: alternate)
        }
        panelController.onCopyMultiple = { [weak self] items, alternate in
            self?.pasteService.copyMultiple(items, alternate: alternate)
        }

        ocrController = OCRController(
            store: store,
            monitor: monitor,
            panelController: panelController
        )
        viewModel.onRecognizeText = { [weak self] item in
            self?.ocrController.recognize(item)
        }
        viewModel.onResumeMonitoring = { [weak self] in self?.monitor.isPaused = false }
        // 理由は、いま見ている場所に出す。パネルを開いていればその中、閉じていればアイコンのそば
        ocrController.onFailure = { [weak self] reason in
            guard let self else { return }
            if self.panelController.isShown {
                self.panelController.viewModel.showNotice(reason)
            } else {
                self.statusBarController?.showNotice(reason)
            }
        }
        viewModel.onToggleTemporaryMode = { [weak self] in
            self?.toggleTemporaryMode()
        }
        viewModel.secretModeShortcutLabel = { [weak self] in
            // 登録できていないキーは案内しない（押しても効かないため）
            guard let settings = self?.shortcutSettings, settings.isRegistered(.temporaryMode) else { return nil }
            return settings.shortcut(for: .temporaryMode).displayString
        }

        hotkeyManager = HotkeyManager(shortcuts: HotkeyPreferences.loadAll()) { [weak self] action in
            switch action {
            case .panel:
                guard let self else { return }
                self.panelController.handlePanelHotkey(
                    requiredModifiers: self.hotkeyManager.shortcut(for: .panel).modifiers,
                    holdSelectEnabled: QuickPastePreferences.loadHoldSelectEnabled()
                )
            case .ocr: self?.ocrController.capture()
            case .temporaryMode: self?.toggleTemporaryMode()
            }
        }
        // 登録できなくてもメニューからは操作できるため、起動自体は続ける
        // （登録に失敗した action は HotkeyManager が個別にログへ残す）
        hotkeyManager.start()
        shortcutSettings = ShortcutSettingsController(hotkeyManager: hotkeyManager)
        excludedAppsSettings = ExcludedAppsSettingsController(apps: excludedApps) { [weak self] apps in
            self?.monitor.updateExcludedApps(apps)
        }

        settingsWindow = SettingsWindowController(
            model: SettingsModel(
                store: store,
                monitor: monitor,
                screenshotWatcher: screenshotWatcher,
                onToggleEncryption: { [weak self] in self?.toggleEncryption() }
            ),
            shortcutSettings: shortcutSettings,
            excludedAppsSettings: excludedAppsSettings
        )

        statusBarController = StatusBarController(
            store: store,
            monitor: monitor,
            panelController: panelController,
            shortcutSettings: shortcutSettings,
            settingsWindow: settingsWindow,
            ocrController: ocrController,
            onToggleTemporaryMode: { [weak self] in self?.toggleTemporaryMode() }
        )
        // self ではなく statusBarController を弱参照で捕まえ、循環参照を作らない
        ocrController.onStatusChange = { [weak statusBarController] state in
            statusBarController?.setIconState(state)
        }

        // App Nap によるポーリング停止を防ぐ（システムのスリープは妨げない）
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "クリップボード監視"
        )

        monitor.start()

        // 保持期間の期限切れを定期的に整理する（5 分間隔）
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            self?.store.applyRetention()
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        retentionTimer = timer
    }

    @objc private func openSettings() {
        // 起動に失敗して終わる途中では、まだ作られていない
        settingsWindow?.show()
    }

    /// 起動中にアプリを開き直したとき。メニューバーのアイコンが隠れていても、
    /// 設定（と、そこからの終了）にたどり着けるようにする
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    /// 保存していない編集があれば、終了してよいかを確かめる
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard panelController?.viewModel.hasUnsavedChanges == true else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "変更を破棄して終了しますか？"
        alert.informativeText = "編集中の内容が保存されていません。キャンセルしてパネルを開くと、続きから編集できます。"
        let quitButton = alert.addButton(withTitle: "破棄して終了")
        // ↩ の勢いで変更を捨てないよう、既定のボタンにしない
        quitButton.hasDestructiveAction = true
        quitButton.keyEquivalent = ""
        alert.addButton(withTitle: "キャンセル")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        screenshotWatcher?.stop()
        if store?.isTemporaryMode == true {
            let discardedIDs = store.endTemporaryMode()
            ImageFileExporter.remove(ids: discardedIDs)
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - シークレットモード

    private func toggleTemporaryMode() {
        if store.isTemporaryMode {
            let discardedIDs = store.endTemporaryMode()
            for id in discardedIDs {
                ThumbnailProvider.shared.invalidate(id: id)
                RichTextProvider.shared.invalidate(id: id)
            }
            ImageFileExporter.remove(ids: discardedIDs)
            monitor.syncChangeCount()
            statusBarController.setTemporaryMode(false)
        } else {
            store.beginTemporaryMode()
            statusBarController.setTemporaryMode(true)
        }
    }

    // MARK: - 履歴暗号化

    private func makeInitialPersistence() -> Persistence? {
        let rootURL = Persistence.defaultRootURL()
        let hasEncrypted = Persistence.hasEncryptedData(at: rootURL)
        let wantsEncryption = EncryptionPreferences.loadEnabled()

        if hasEncrypted {
            return openEncryptedPersistence(rootURL: rootURL)
        }

        if wantsEncryption {
            do {
                let keyData = try KeychainKeyStore.loadOrCreateKey()
                let cipher = try HistoryCipher(keyData: keyData)
                let persistence = try Persistence(rootURL: rootURL, cipher: cipher)
                try persistence.migrateAllFiles(to: cipher)
                EncryptionPreferences.save(enabled: true)
                return persistence
            } catch {
                Log.error("暗号化の初期化に失敗したため平文で起動します: \(error)")
                showWarningAlert(
                    title: "履歴の暗号化を開始できませんでした",
                    message: """
                    今回は暗号化をオフにして起動します。メニューの「設定…」>「プライバシー」から後から有効にできます。
                    詳細: \(errorDescription(error))
                    """
                )
                EncryptionPreferences.save(enabled: false)
                return openPlainPersistence(rootURL: rootURL)
            }
        }

        return openPlainPersistence(rootURL: rootURL)
    }

    private func openEncryptedPersistence(rootURL: URL) -> Persistence? {
        while true {
            let keyData: Data?
            do {
                keyData = try KeychainKeyStore.loadKey()
            } catch let error as KeychainKeyStore.KeychainKeyError {
                if case .userCanceledOrDenied = error {
                    if askRetryKeychain() { continue }
                    return nil
                }
                showFatalStorageAlert(
                    rootURL: rootURL,
                    title: "暗号化された履歴を開けませんでした",
                    message: """
                    キーチェーンから暗号化キーを取得できなかったため、既存データを保護して終了します。
                    詳細: \(error.userMessage)
                    """
                )
                return nil
            } catch {
                showFatalStorageAlert(
                    rootURL: rootURL,
                    title: "暗号化された履歴を開けませんでした",
                    message: """
                    キーチェーンの読み込み中にエラーが発生したため、既存データを保護して終了します。
                    詳細: \(error.localizedDescription)
                    """
                )
                return nil
            }

            guard let keyData else {
                showFatalStorageAlert(
                    rootURL: rootURL,
                    title: "暗号化キーが見つかりませんでした",
                    message: """
                    保存済みの履歴は暗号化されていますが、macOS キーチェーンに復号用の鍵が見つかりませんでした。
                    既存データを上書きしないよう PasteDeck を終了します。
                    """
                )
                return nil
            }

            do {
                let cipher = try HistoryCipher(keyData: keyData)
                let persistence = try Persistence(rootURL: rootURL, cipher: cipher)
                guard persistence.canReadIndex() else {
                    showFatalStorageAlert(
                        rootURL: rootURL,
                        title: "履歴データを復号できませんでした",
                        message: """
                        暗号化キーと保存済みの履歴が一致しません。既存データを保護して終了します。
                        """
                    )
                    return nil
                }
                try persistence.migrateAllFiles(to: cipher)
                EncryptionPreferences.save(enabled: true)
                return persistence
            } catch {
                showFatalStorageAlert(
                    rootURL: rootURL,
                    title: "履歴データの準備に失敗しました",
                    message: """
                    暗号化ファイルの確認または移行に失敗したため、既存データを保護して終了します。
                    詳細: \(errorDescription(error))
                    """
                )
                return nil
            }
        }
    }

    private func openPlainPersistence(rootURL: URL) -> Persistence? {
        do {
            return try Persistence(rootURL: rootURL, cipher: nil)
        } catch {
            Log.error("保存先ディレクトリを作成できませんでした: \(error)")
            return nil
        }
    }

    private func toggleEncryption() {
        guard !store.isTemporaryMode else { return }
        let rootURL = store.persistence.rootURL

        if store.persistence.isEncrypted {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "履歴の暗号化をオフにしますか？"
            alert.informativeText = "保存済みの履歴ファイル（items.json と flavors/*.plist）を平文に戻します。他のアプリやスクリプトから内容を読める状態になります。"
            alert.addButton(withTitle: "オフにする")
            alert.addButton(withTitle: "キャンセル")
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            do {
                // 復号中は読み込み口が平文・暗号文の両方を扱えるため、先にファイルを変換する
                try store.persistence.migrateAllFiles(to: nil)
                let plain = try Persistence(rootURL: rootURL, cipher: nil)
                store.updatePersistence(plain)
                EncryptionPreferences.save(enabled: false)
            } catch {
                showWarningAlert(
                    title: "履歴の暗号化をオフにできませんでした",
                    message: "詳細: \(errorDescription(error))"
                )
            }
        } else {
            do {
                let keyData = try KeychainKeyStore.loadOrCreateKey()
                let cipher = try HistoryCipher(keyData: keyData)
                let encrypted = try Persistence(rootURL: rootURL, cipher: cipher)
                // 移行中の読み込み競合を防ぐため、先に encrypted へ差し替えてから変換する
                store.updatePersistence(encrypted)
                try encrypted.migrateAllFiles(to: cipher)
                EncryptionPreferences.save(enabled: true)
            } catch {
                showWarningAlert(
                    title: "履歴の暗号化を有効にできませんでした",
                    message: "詳細: \(errorDescription(error))"
                )
            }
        }
    }

    private func askRetryKeychain() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "キーチェーンへのアクセスが必要です"
        alert.informativeText = """
        暗号化された履歴を読み込むには、macOS キーチェーンの「PasteDeck 履歴暗号化キー」へのアクセスを許可してください。
        既存データは変更されていません。
        """
        alert.addButton(withTitle: "再試行")
        alert.addButton(withTitle: "PasteDeck を終了")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showFatalStorageAlert(rootURL: URL, title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "終了")
        alert.addButton(withTitle: "フォルダを開く")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(rootURL)
        }
    }

    private func showWarningAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func errorDescription(_ error: Error) -> String {
        if let keychainError = error as? KeychainKeyStore.KeychainKeyError {
            return keychainError.userMessage
        }
        return error.localizedDescription
    }
}
