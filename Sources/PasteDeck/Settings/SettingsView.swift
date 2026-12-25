import PasteCore
import SwiftUI

enum SettingsTab: Hashable {
    case general
    case appearance
    case controls
    case reading
    case history
    case privacy
    case permissions
}

/// 開いているタブ。ウィンドウを閉じて開き直しても同じタブに戻る
final class SettingsNavigation: ObservableObject {
    @Published var tab = SettingsTab.general
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var navigation: SettingsNavigation

    let shortcutView: ShortcutSettingsView
    let excludedAppsView: ExcludedAppsSettingsView
    /// 「操作」タブを離れるときに呼ぶ（ショートカットの記録をやめる）
    let onLeaveShortcuts: () -> Void
    let onClose: () -> Void

    private static let panePadding: Double = 20

    var body: some View {
        TabView(selection: $navigation.tab) {
            generalPane
                .tabItem { Text("一般") }
                .tag(SettingsTab.general)
            appearancePane
                .tabItem { Text("表示") }
                .tag(SettingsTab.appearance)
            controlsPane
                .tabItem { Text("操作") }
                .tag(SettingsTab.controls)
            readingPane
                .tabItem { Text("文字読み取り") }
                .tag(SettingsTab.reading)
            historyPane
                .tabItem { Text("履歴") }
                .tag(SettingsTab.history)
            privacyPane
                .tabItem { Text("プライバシー") }
                .tag(SettingsTab.privacy)
            permissionsPane
                .tabItem { Text("権限") }
                .tag(SettingsTab.permissions)
        }
        .modifier(InWindowTabStyle())
        .padding(12)
        .frame(
            width: SettingsWindowController.contentSize.width,
            height: SettingsWindowController.contentSize.height
        )
        // メニューバーに「閉じる」の項目が無いアプリなので、⌘W をこのウィンドウだけで受ける
        .background(
            Button("閉じる", action: onClose)
                .keyboardShortcut("w", modifiers: .command)
                .hidden()
        )
        .onChange(of: navigation.tab) { oldTab, _ in
            if oldTab == .controls {
                onLeaveShortcuts()
            }
        }
    }

    // MARK: - 一般

    private var generalPane: some View {
        Form {
            Toggle(
                "ログイン時に起動",
                isOn: binding(\.launchesAtLogin) { model.setLaunchesAtLogin($0) }
            )
        }
        .formStyle(.grouped)
    }

    // MARK: - 表示

    private var appearancePane: some View {
        Form {
            Section {
                Picker("表示スタイル", selection: binding(\.panelStyle) { model.setPanelStyle($0) }) {
                    ForEach(PanelStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }
            } footer: {
                note("次にパネルを開くときから変わります。メニューバーのメニューからも切り替えられます。")
            }

            Section {
                Picker("パレットの位置", selection: binding(\.palettePlacement) { model.setPalettePlacement($0) }) {
                    ForEach(PalettePlacement.allCases, id: \.self) { placement in
                        Text(placement.title).tag(placement)
                    }
                }
                .disabled(!model.panelStyle.supportsCursorPlacement)
            } footer: {
                note(
                    model.panelStyle.supportsCursorPlacement
                        ? "「カーソル位置」は、文字を入力している位置のすぐ下に開きます。入力位置を調べるためにアクセシビリティの許可を使います。"
                        : "下端バーでは使えません。コマンドパレットかコンパクトパレットのときに効きます。"
                )
            }

            Section {
                Picker("パレットの大きさ", selection: binding(\.paletteSize) { model.setPaletteSize($0) }) {
                    ForEach(PaletteSize.allCases, id: \.self) { size in
                        Text(size.title).tag(size)
                    }
                }
                .disabled(!model.panelStyle.isFloatingDialog)
            } footer: {
                note(
                    model.panelStyle.isFloatingDialog
                        ? "文字と余白をまとめて拡大します。「自動」は、大きな画面ほど大きく表示します。画面に収まらない大きさを選んだときは、収まる大きさまで下げます。"
                        : "下端バーでは使えません。コマンドパレットかコンパクトパレットのときに効きます。"
                )
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 操作

    private var controlsPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ショートカット")
                .font(.system(size: 13, weight: .semibold))
            shortcutView

            Divider()

            Toggle(isOn: binding(\.isHoldSelectEnabled) { model.setHoldSelectEnabled($0) }) {
                labeled(
                    "片手ホールド選択",
                    "パネルを開くショートカットの修飾キーを押したまま繰り返すと選択が進み、離すと貼り付けます。"
                )
            }
            Toggle(isOn: binding(\.isDoubleCopyEditEnabled) { model.setDoubleCopyEditEnabled($0) }) {
                labeled("⌘C 2 回押しで即編集", "同じ内容を素早く 2 回コピーすると、編集画面を開きます。")
            }

            Spacer(minLength: 0)
        }
        .padding(Self.panePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 文字読み取り

    private var readingPane: some View {
        Form {
            Section {
                Picker("出力形式", selection: binding(\.outputFormat) { model.setOutputFormat($0) }) {
                    ForEach(OutputFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
            } footer: {
                note("メニューバーのメニューからも切り替えられます。")
            }

            Section {
                Toggle(
                    "AI 校正（Apple Intelligence）",
                    isOn: binding(\.isAIPolishEnabled) { model.setAIPolishEnabled($0) }
                )
                .disabled(model.aiPolishUnavailableReason != nil)
            } footer: {
                note(
                    model.aiPolishUnavailableReason.map { "この Mac では使えません（\($0)）" }
                        ?? "読み取りの誤認識だけを直します。内容の要約や言い換えはしません。"
                )
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 履歴

    private var historyPane: some View {
        Form {
            Section("保持") {
                Picker("件数上限", selection: binding(\.maxItems) { model.setMaxItems($0) }) {
                    ForEach(SettingsModel.maxItemsChoices) { choice in
                        Text(choice.title).tag(choice.value)
                    }
                }
                Picker("保持期間", selection: binding(\.maxAgeSeconds) { model.setMaxAgeSeconds($0) }) {
                    ForEach(SettingsModel.maxAgeChoices) { choice in
                        Text(choice.title).tag(choice.value)
                    }
                }
            }

            Section {
                Toggle(
                    "スクリーンショットを自動取り込み",
                    isOn: binding(\.isScreenshotCaptureEnabled) { model.setScreenshotCaptureEnabled($0) }
                )
                Toggle(
                    "Finder の画像コピーを画像として取り込み",
                    isOn: binding(\.isFinderImageImportEnabled) { model.setFinderImageImportEnabled($0) }
                )
            } header: {
                Text("取り込み")
            } footer: {
                if let issue = model.screenshotIssue {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Section("消去") {
                HStack {
                    labeled(
                        "ピン留めしていない履歴",
                        model.unpinnedCount > 0 ? "\(model.unpinnedCount) 件あります。" : "消せる履歴はありません。"
                    )
                    Spacer()
                    Button("消去…", role: .destructive) { model.clearUnpinnedHistory() }
                        .disabled(model.unpinnedCount == 0)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - プライバシー

    private var privacyPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(get: { model.isEncrypted }, set: { _ in model.toggleEncryption() })) {
                labeled(
                    "履歴を暗号化（AES-256）",
                    model.isTemporaryMode
                        ? "シークレットモード中は変更できません。"
                        : "履歴ファイルを暗号化して保存します。鍵は macOS のキーチェーンに置きます。"
                )
            }
            .disabled(model.isTemporaryMode)

            Divider()

            excludedAppsView
        }
        .padding(Self.panePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 権限

    private var permissionsPane: some View {
        Form {
            Section {
                permissionRow(
                    title: "アクセシビリティ",
                    detail: "選んだ項目の貼り付けと、入力位置の取得に使います。",
                    isGranted: model.isAccessibilityTrusted,
                    action: model.openAccessibilitySettings
                )
                permissionRow(
                    title: "画面収録",
                    detail: "画面の文字の読み取りに使います。変更したあとは、アプリの再起動が必要です。",
                    isGranted: model.isScreenRecordingAllowed,
                    action: model.openScreenRecordingSettings
                )
                permissionRow(
                    title: "ファイルとフォルダ",
                    detail: "スクリーンショットの自動取り込みで、保存先のフォルダを読むために使います。",
                    isGranted: model.isScreenshotFolderAccessDenied ? false : nil,
                    action: model.openFolderSettings
                )
            } footer: {
                note(
                    "システム設定ではオンなのに「未許可」と出るときは、アプリを入れ替えたために許可が無効になっています。"
                        + "システム設定でオフにしてオンに戻すか、一覧から PasteDeck を消して追加し直してください。"
                )
            }
        }
        .formStyle(.grouped)
    }

    /// `isGranted` が nil のときは、状態を調べる手段が無いので印を出さない
    private func permissionRow(
        title: String,
        detail: String,
        isGranted: Bool?,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            labeled(title, detail)
            Spacer()
            if let isGranted {
                Label(
                    isGranted ? "許可済み" : "未許可",
                    systemImage: isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .font(.system(size: 12))
                .foregroundStyle(isGranted ? Color.green : Color.orange)
                .fixedSize()
            }
            Button("設定を開く…", action: action)
        }
    }

    // MARK: - 部品

    /// モデルの値を読み、変更はモデルの操作へ渡す。値はモデルが読み直して決める
    private func binding<Value>(
        _ keyPath: KeyPath<SettingsModel, Value>,
        set: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { model[keyPath: keyPath] }, set: set)
    }

    private func labeled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// タブをウィンドウの中に並べる。
///
/// 指定しないと、macOS 26 以降の見た目ではタブがウィンドウ上端のツールバーへ移る。
/// 7 つ並べるには 658pt 要り、設定ウィンドウの幅（580pt）では全部が「≫」に畳まれてしまう。
/// macOS 14 は指定しなくてもウィンドウの中に並ぶ
private struct InWindowTabStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.tabViewStyle(.grouped)
        } else {
            content
        }
    }
}
