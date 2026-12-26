import PasteCore
import SwiftUI

/// 設定ウィンドウのタブ。並びはツールバーの並びと同じ。
/// HIG の上限の目安に合わせて 5 つまでにする（増やすときは、近いタブの中に区切りを足す）
enum SettingsTab: Int, CaseIterable {
    case general
    case appearance
    case controls
    case history
    case privacy

    /// ツールバーのボタン名。表示中はウィンドウの名前にもなる
    var title: String {
        switch self {
        case .general: return "一般"
        case .appearance: return "表示"
        case .controls: return "操作"
        case .history: return "履歴"
        case .privacy: return "プライバシー"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "macwindow"
        case .controls: return "keyboard"
        case .history: return "clock.arrow.circlepath"
        case .privacy: return "hand.raised"
        }
    }

    /// 中身の大きさ。幅はそろえ、高さだけ中身に合わせる。収まらない分はスクロールする
    var contentSize: CGSize {
        let height: CGFloat
        switch self {
        case .general: height = 330
        case .appearance: height = 400
        case .controls: height = 440
        case .history: height = 440
        case .privacy: height = 600
        }
        return CGSize(width: 580, height: height)
    }
}

/// 設定ウィンドウの 1 タブ分の中身
struct SettingsView: View {
    let tab: SettingsTab
    @ObservedObject var model: SettingsModel

    let shortcutView: ShortcutSettingsView
    let excludedAppsView: ExcludedAppsSettingsView
    let onClose: () -> Void

    var body: some View {
        pane
            .formStyle(.grouped)
            .frame(width: tab.contentSize.width, height: tab.contentSize.height)
            // メニューバーに「閉じる」の項目が無いアプリなので、⌘W をこのウィンドウだけで受ける
            .background(
                Button("閉じる", action: onClose)
                    .keyboardShortcut("w", modifiers: .command)
                    .hidden()
            )
    }

    @ViewBuilder
    private var pane: some View {
        switch tab {
        case .general: generalPane
        case .appearance: appearancePane
        case .controls: controlsPane
        case .history: historyPane
        case .privacy: privacyPane
        }
    }

    // MARK: - 一般

    private var generalPane: some View {
        Form {
            Section {
                Toggle(
                    "ログイン時に起動",
                    isOn: binding(\.launchesAtLogin) { model.setLaunchesAtLogin($0) }
                )
            }

            Section {
                Picker("出力形式", selection: binding(\.outputFormat) { model.setOutputFormat($0) }) {
                    ForEach(OutputFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
                Toggle(isOn: binding(\.isAIPolishEnabled) { model.setAIPolishEnabled($0) }) {
                    labeled(
                        "AI 校正（Apple Intelligence）",
                        model.aiPolishUnavailableReason.map { "この Mac では使えません（\($0)）" }
                            ?? "読み取りの誤認識だけを直します。内容の要約や言い換えはしません。"
                    )
                }
                .disabled(model.aiPolishUnavailableReason != nil)
            } header: {
                Text("文字読み取り")
            } footer: {
                note("出力形式は、メニューバーのメニューからも切り替えられます。")
            }
        }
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
    }

    // MARK: - 操作

    private var controlsPane: some View {
        Form {
            shortcutView

            Section("すばやい操作") {
                Toggle(isOn: binding(\.isHoldSelectEnabled) { model.setHoldSelectEnabled($0) }) {
                    labeled(
                        "片手ホールド選択",
                        "パネルを開くショートカットの修飾キーを押したまま繰り返すと選択が進み、離すと貼り付けます。"
                    )
                }
                Toggle(isOn: binding(\.isDoubleCopyEditEnabled) { model.setDoubleCopyEditEnabled($0) }) {
                    labeled("⌘C 2 回押しで即編集", "同じ内容を素早く 2 回コピーすると、編集画面を開きます。")
                }
            }
        }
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
                    WarningLabel(text: issue)
                        .font(.callout)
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
    }

    // MARK: - プライバシー

    private var privacyPane: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.isEncrypted }, set: { _ in model.toggleEncryption() })) {
                    labeled(
                        "履歴を暗号化（AES-256）",
                        model.isTemporaryMode
                            ? "シークレットモード中は変更できません。"
                            : "履歴ファイルを暗号化して保存します。鍵は macOS のキーチェーンに置きます。"
                    )
                }
                .disabled(model.isTemporaryMode)
            }

            permissionsSection

            excludedAppsView
        }
    }

    private var permissionsSection: some View {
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
        } header: {
            Text("権限")
        } footer: {
            note(
                "システム設定ではオンなのに「未許可」と出るときは、アプリを入れ替えたために許可が無効になっています。"
                    + "システム設定でオフにしてオンに戻すか、一覧から PasteDeck を消して追加し直してください。"
            )
        }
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
                // 色はアイコンだけに付ける。緑やオレンジの小さな文字は、明るい地で読みにくい
                Label {
                    Text(isGranted ? "許可済み" : "未許可")
                } icon: {
                    Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(isGranted ? Color.green : Color.orange)
                }
                .font(.system(size: 12))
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
