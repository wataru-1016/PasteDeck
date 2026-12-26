import AppKit
import SwiftUI

/// 設定ウィンドウ。メニューの「設定…」から開く
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private let shortcutSettings: ShortcutSettingsController
    private let excludedAppsSettings: ExcludedAppsSettingsController
    private var window: NSWindow?
    private var activationObserver: NSObjectProtocol?

    init(
        model: SettingsModel,
        shortcutSettings: ShortcutSettingsController,
        excludedAppsSettings: ExcludedAppsSettingsController
    ) {
        self.model = model
        self.shortcutSettings = shortcutSettings
        self.excludedAppsSettings = excludedAppsSettings
        super.init()

        // システム設定で権限を変えて戻ってきたときに、表示を合わせ直す
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.model.reload()
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func show() {
        model.reload()
        shortcutSettings.prepare()
        excludedAppsSettings.prepare()

        let isNewWindow = window == nil
        let window = self.window ?? makeWindow()
        self.window = window
        shortcutSettings.hostWindow = window
        excludedAppsSettings.hostWindow = window

        // メニューバーアプリ（.accessory）はアクティブ化しないとウィンドウが前面に出ない
        NSApp.activate(ignoringOtherApps: true)
        if isNewWindow {
            (window.contentViewController as? SettingsTabViewController)?.fitWindow()
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// メニューやホットキーで状態が変わったあと、開いているウィンドウの表示を合わせ直す
    func windowDidBecomeKey(_ notification: Notification) {
        model.reload()
    }

    /// 記録中に別のアプリへ移ると、外したホットキーが戻らないまま使えなくなる
    func windowDidResignKey(_ notification: Notification) {
        shortcutSettings.stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        // 記録中のまま閉じると、外したホットキーが戻らない
        shortcutSettings.stopRecording()
    }

    private func makeWindow() -> NSWindow {
        let tabs = SettingsTabViewController { tab in
            SettingsView(
                tab: tab,
                model: model,
                shortcutView: shortcutSettings.makeView(),
                excludedAppsView: excludedAppsSettings.makeView(),
                onClose: { [weak self] in self?.window?.close() }
            )
        }
        tabs.onLeave = { [weak self] tab in
            // 記録中のまま「操作」を離れると、外したホットキーが戻らない
            if tab == .controls { self?.shortcutSettings.stopRecording() }
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }
}
