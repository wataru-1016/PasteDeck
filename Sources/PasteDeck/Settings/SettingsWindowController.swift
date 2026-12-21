import AppKit
import SwiftUI

/// 設定ウィンドウ。メニューの「設定…」から開く
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let contentSize = CGSize(width: 580, height: 480)

    let model: SettingsModel
    private let shortcutSettings: ShortcutSettingsController
    private let excludedAppsSettings: ExcludedAppsSettingsController
    private let navigation = SettingsNavigation()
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
        let view = SettingsView(
            model: model,
            navigation: navigation,
            shortcutView: shortcutSettings.makeView(),
            excludedAppsView: excludedAppsSettings.makeView(),
            onLeaveShortcuts: { [weak self] in self?.shortcutSettings.stopRecording() },
            onClose: { [weak self] in self?.window?.close() }
        )
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "PasteDeck の設定"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }
}
