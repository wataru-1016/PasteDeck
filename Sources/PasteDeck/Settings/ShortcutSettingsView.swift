import PasteCore
import SwiftUI

/// ショートカット設定の状態。キー入力の受け取りは
/// `ShortcutSettingsController` が担い、ここは表示のための値だけを持つ
final class ShortcutSettingsModel: ObservableObject {
    @Published var shortcuts: [HotkeyAction: HotkeyShortcut]
    /// どの行のキーを待ち受けているか。nil の間はキー入力をそのままウィンドウへ流す。
    /// 行を選ばせてから記録するのは、2 枠を同時に開くと入力先が分からなくなるため
    @Published var recordingAction: HotkeyAction?
    /// 登録できなかった理由。押し直せるよう、表示したまま待ち受けは続ける
    @Published var errorMessage: String?

    init(shortcuts: [HotkeyAction: HotkeyShortcut]) {
        self.shortcuts = shortcuts
    }

    func shortcut(for action: HotkeyAction) -> HotkeyShortcut {
        shortcuts[action] ?? action.defaultShortcut
    }
}

/// 「操作」タブのフォームに置く区切り。行の枠はフォームに任せる
struct ShortcutSettingsView: View {
    @ObservedObject var model: ShortcutSettingsModel

    let onStartRecording: (HotkeyAction) -> Void
    let onReset: (HotkeyAction) -> Void

    private static let keycapFontSize: Double = 13

    var body: some View {
        Section {
            ForEach(HotkeyAction.allCases, id: \.self) { action in
                row(for: action)
            }
        } header: {
            Text("ショートカット")
        } footer: {
            status
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 1 つの action の行。記録中はキーの枠を強調して「ここが変わる」ことを示す
    private func row(for action: HotkeyAction) -> some View {
        let isRecording = model.recordingAction == action
        let shortcut = model.shortcut(for: action)
        return HStack(spacing: 12) {
            Text(action.displayName)
            Spacer()
            KeycapView(
                key: isRecording ? "キーを入力…" : shortcut.displayString,
                fontSize: Self.keycapFontSize,
                minWidth: 0
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.keycapFontSize * 0.42, style: .continuous)
                    .stroke(isRecording ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            // 行のクリックでも始められるが、キーボードと読み上げでも変えられるようボタンを置く
            Button("変更") { onStartRecording(action) }
                .disabled(isRecording)
                .accessibilityLabel("\(action.displayName)のショートカットを変更")
                .accessibilityValue(shortcut.displayString)
            Button("初期設定に戻す") { onReset(action) }
                .accessibilityLabel("\(action.displayName)のショートカットを初期設定に戻す")
                .disabled(shortcut == action.defaultShortcut)
        }
        .contentShape(Rectangle())
        .onTapGesture { onStartRecording(action) }
    }

    @ViewBuilder
    private var status: some View {
        if let errorMessage = model.errorMessage {
            WarningLabel(text: errorMessage, tint: .red)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        } else if let action = model.recordingAction {
            Text("「\(action.displayName)」の新しいキーを押してください（⌘ ⌃ ⌥ のいずれかを含む組み合わせ）")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("「変更」を押してから、新しいキーを押してください。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
