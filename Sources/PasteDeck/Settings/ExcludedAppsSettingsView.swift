import AppKit
import PasteCore
import SwiftUI

/// 除外アプリ設定の状態
final class ExcludedAppsSettingsModel: ObservableObject {
    @Published var apps: [ExcludedApp]
    @Published var runningApps: [ExcludedApp] = []
    @Published var statusMessage: String?

    init(apps: [ExcludedApp]) {
        self.apps = apps
    }
}

/// 「プライバシー」タブのフォームに置く区切り。一覧はフォームの行として並べる
struct ExcludedAppsSettingsView: View {
    @ObservedObject var model: ExcludedAppsSettingsModel

    let onAddRunningApp: (ExcludedApp) -> Void
    let onChooseApps: () -> Void
    let onRemoveApp: (String) -> Void

    var body: some View {
        Section {
            if model.apps.isEmpty {
                Text("除外アプリはまだ登録されていません")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.apps) { app in
                    row(for: app)
                }
            }
            addButtons
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("除外アプリ")
                Text("登録したアプリが前面にある間のコピーは履歴に残しません。")
                    .font(.callout)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let statusMessage = model.statusMessage {
                    WarningLabel(text: statusMessage)
                }
                Text("パスワードマネージャーの秘匿コピーは、登録なしでも自動で除外されます。")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var addButtons: some View {
        HStack(spacing: 8) {
            Menu {
                if model.runningApps.isEmpty {
                    Text("追加できる起動中アプリはありません")
                } else {
                    ForEach(model.runningApps) { app in
                        Button {
                            onAddRunningApp(app)
                        } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                Image(nsImage: AppIconProvider.icon(forBundleID: app.bundleID))
                            }
                        }
                    }
                }
            } label: {
                Label("起動中のアプリから追加", systemImage: "plus.app")
            }
            .fixedSize()

            Button("アプリを選択…", action: onChooseApps)
            Spacer()
        }
    }

    private func row(for app: ExcludedApp) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIconProvider.icon(forBundleID: app.bundleID))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .lineLimit(1)
                Text(app.bundleID)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                onRemoveApp(app.bundleID)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("除外を解除")
            .accessibilityLabel("\(app.name) の除外を解除")
        }
    }
}
