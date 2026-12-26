import AppKit
import PasteCore
import SwiftUI

/// 履歴 1 件分（カードと行）を、読み上げで 1 つの項目として伝える。
///
/// カードと行はクリックとドラッグのジェスチャーで動くため、そのままでは中の文字やアイコンが
/// ばらばらに読まれ、選択中かどうかも、何ができるかも伝わらない。ポインタを合わせたときだけ
/// 出るボタンの操作も、ここで「アクション」として渡す
private struct ItemAccessibility: ViewModifier {
    let item: ClipboardItem
    let isSelected: Bool
    let markOrder: Int?
    let viewModel: PanelViewModel

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ItemDisplay.spokenLabel(for: item))
            .accessibilityValue(value)
            .accessibilityHint("押すと貼り付けます")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { viewModel.activate(item) }
            .accessibilityActions {
                Button("選択") { viewModel.select(item) }
                Button("コピー") { viewModel.copy(item) }
                Button("プレビュー") { viewModel.beginPreview(item) }
                if ItemPreviewMeta.canEdit(item) {
                    Button("編集") { viewModel.edit(item) }
                }
                if item.kind == .image {
                    Button("文字を読み取る") { viewModel.recognize(item) }
                }
                Button(markOrder == nil ? "複数選択に追加" : "複数選択から外す") { viewModel.toggleMark(item) }
                Button(item.isPinned ? "ピンを外す" : "ピン留め") { viewModel.togglePin(item) }
                Button("削除") { viewModel.delete(item) }
            }
    }

    private var value: String {
        [
            item.isPinned ? "ピン留め" : nil,
            markOrder.map { "複数選択の \($0) 番目" },
        ].compactMap { $0 }.joined(separator: "、")
    }
}

extension View {
    func itemAccessibility(
        _ item: ClipboardItem,
        isSelected: Bool,
        markOrder: Int?,
        viewModel: PanelViewModel
    ) -> some View {
        modifier(ItemAccessibility(item: item, isSelected: isSelected, markOrder: markOrder, viewModel: viewModel))
    }

    /// 編集画面や拡大プレビューを重ねている間、裏の一覧を操作と読み上げの対象から外す。
    /// 外さないと、Tab で移るフォーカスが、見えない裏のボタンへ入ってしまう
    func inactiveBehindOverlay(_ isShowingOverlay: Bool) -> some View {
        disabled(isShowingOverlay)
            .accessibilityHidden(isShowingOverlay)
    }
}

/// 選択の移動を読み上げる。矢印キーで選び直してもフォーカスは検索欄にあるため、
/// 知らせないと、どの項目を選んだのかが VoiceOver に伝わらない
enum SelectionAnnouncer {
    static func announce(_ item: ClipboardItem?) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let item else { return }
        AccessibilityNotification.Announcement(ItemDisplay.spokenLabel(for: item)).post()
    }
}

extension ItemDisplay {
    /// 読み上げでの 1 件分の言い方。種別・内容・コピー元・時間・大きさの順に伝える
    static func spokenLabel(for item: ClipboardItem) -> String {
        [
            item.kind.label,
            PaletteItemRow.summary(for: item),
            item.sourceAppName ?? "不明なアプリ",
            relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date()),
            item.kind == .link ? nil : metaLabel(for: item),
        ].compactMap { $0 }.joined(separator: "、")
    }
}
