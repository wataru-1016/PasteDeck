import AppKit
import PasteCore
import SwiftUI

/// 除外アプリ設定ウィンドウの状態
final class ExcludedAppsSettingsModel: ObservableObject {
    @Published var apps: [ExcludedApp]
    @Published var runningApps: [ExcludedApp] = []
    @Published var statusMessage: String?

    init(apps: [ExcludedApp]) {
        self.apps = apps
    }
}

struct ExcludedAppsSettingsView: View {
    @ObservedObject var model: ExcludedAppsSettingsModel

    let onAddRunningApp: (ExcludedApp) -> Void
    let onChooseApps: () -> Void
    let onRemoveApp: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("除外アプリ")
                    .font(.system(size: 15, weight: .semibold))
                Text("登録したアプリが前面にある間のコピーは履歴に残しません。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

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

                Button("アプリを選択…", action: onChooseApps)
                Spacer()
            }

            listContent

            if let statusMessage = model.statusMessage {
                Label(statusMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text("パスワードマネージャーの秘匿コピーは、登録なしでも自動で除外されます。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("完了", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460, height: 420)
    }

    private var listContent: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Group {
            if model.apps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "app.badge.checkmark")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text("除外アプリはまだ登録されていません")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("上のボタンから追加できます")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.apps) { app in
                            row(for: app)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(Color.primary.opacity(0.02)))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }

    private func row(for app: ExcludedApp) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIconProvider.icon(forBundleID: app.bundleID))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(app.bundleID)
                    .font(.caption2)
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
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}
