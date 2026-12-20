import AppKit
import PasteCore
import SwiftUI
import UniformTypeIdentifiers

/// 除外アプリ設定ウィンドウ。起動中アプリまたは `.app` 選択から Bundle ID を登録する
final class ExcludedAppsSettingsController: NSObject, NSWindowDelegate {
    private let model: ExcludedAppsSettingsModel
    private let onUpdate: ([ExcludedApp]) -> Void
    private var window: NSWindow?

    init(apps: [ExcludedApp], onUpdate: @escaping ([ExcludedApp]) -> Void) {
        self.model = ExcludedAppsSettingsModel(apps: apps)
        self.onUpdate = onUpdate
        super.init()
    }

    var currentCount: Int {
        model.apps.count
    }

    func show() {
        model.statusMessage = nil
        refreshRunningApps()

        let window = self.window ?? makeWindow()
        self.window = window

        // メニューバーアプリ（.accessory）はアクティブ化しないとウィンドウが前面に出ない
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let view = ExcludedAppsSettingsView(
            model: model,
            onAddRunningApp: { [weak self] app in self?.add(app) },
            onChooseApps: { [weak self] in self?.chooseApps() },
            onRemoveApp: { [weak self] bundleID in self?.remove(bundleID: bundleID) },
            onClose: { [weak self] in self?.window?.close() }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "除外アプリ設定"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    private func refreshRunningApps() {
        let selfBundleID = Bundle.main.bundleIdentifier
        let excludedSet = ExcludedAppRules.bundleIDSet(from: model.apps)
        let selfNormalized = selfBundleID.map(ExcludedAppRules.normalizedBundleID)

        var seen = Set<String>()
        var result: [ExcludedApp] = []
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            guard let bundleID = running.bundleIdentifier else { continue }
            let normalized = ExcludedAppRules.normalizedBundleID(bundleID)
            guard !normalized.isEmpty,
                  normalized != selfNormalized,
                  !excludedSet.contains(normalized),
                  seen.insert(normalized).inserted
            else { continue }
            let name = running.localizedName ?? bundleID
            result.append(ExcludedApp(bundleID: bundleID, name: name))
        }

        model.runningApps = result.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.bundleID < rhs.bundleID
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.title = "除外するアプリを選択"
        panel.message = "選択したアプリが前面にある間のコピーは履歴に残しません。"
        panel.prompt = "追加"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.addApplications(at: panel.urls)
        }
    }

    private func addApplications(at urls: [URL]) {
        let selfBundleID = Bundle.main.bundleIdentifier
        var updated = model.apps
        var skippedSelf = false
        var skippedInvalid = false

        for url in urls {
            guard let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier,
                  !ExcludedAppRules.normalizedBundleID(bundleID).isEmpty
            else {
                skippedInvalid = true
                continue
            }
            if let selfBundleID,
               ExcludedAppRules.normalizedBundleID(bundleID) == ExcludedAppRules.normalizedBundleID(selfBundleID) {
                skippedSelf = true
                continue
            }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            updated = ExcludedAppRules.adding(
                ExcludedApp(bundleID: bundleID, name: name),
                to: updated,
                ignoringBundleID: selfBundleID
            )
        }

        if updated != model.apps {
            apply(updated)
            model.statusMessage = nil
        }
        if skippedSelf {
            model.statusMessage = "PasteDeck 自身は除外できません。"
        } else if skippedInvalid {
            model.statusMessage = "一部のアプリから Bundle ID を取得できませんでした。"
        }
    }

    private func add(_ app: ExcludedApp) {
        let updated = ExcludedAppRules.adding(
            app,
            to: model.apps,
            ignoringBundleID: Bundle.main.bundleIdentifier
        )
        guard updated != model.apps else { return }
        model.statusMessage = nil
        apply(updated)
    }

    private func remove(bundleID: String) {
        let updated = ExcludedAppRules.removing(bundleID: bundleID, from: model.apps)
        guard updated != model.apps else { return }
        model.statusMessage = nil
        apply(updated)
    }

    private func apply(_ apps: [ExcludedApp]) {
        model.apps = apps
        ExcludedAppPreferences.save(apps)
        onUpdate(apps)
        refreshRunningApps()
    }
}
