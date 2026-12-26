import SwiftUI

/// 保存していない変更を捨ててよいかの確認。編集画面の上に重ねる。
///
/// `NSAlert` にすると、パネルがキーウィンドウでなくなって閉じてしまう。
/// キー操作は `PanelController.handleDiscardConfirmationKey(_:modifiers:)` が担当する。
/// ↩ を押し続けた勢いで捨てないよう、どちらのボタンも ↩ には割り当てない
struct DiscardConfirmation: View {
    @ObservedObject var viewModel: PanelViewModel
    @Environment(\.paletteScale) private var scale

    var body: some View {
        ZStack {
            // 裏の編集画面を押せないように全面を覆う
            Rectangle()
                .fill(.black.opacity(0.35))
                .contentShape(Rectangle())
                .onTapGesture {}

            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            Text("変更を破棄しますか？")
                .font(.system(size: 14 * scale, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("保存していない変更は失われます。")
                .font(.system(size: 13 * scale))
            HStack(spacing: 8 * scale) {
                Spacer(minLength: 0)
                button("キャンセル", key: "esc", action: viewModel.continueEditing)
                button("破棄", key: "⌘⌫", role: .destructive, action: viewModel.cancelEditing)
            }
            .scaledControl(scale: scale)
            .padding(.top, 6 * scale)
        }
        .padding(18 * scale)
        .frame(width: 320 * scale)
        .modifier(OverlayCard(scale: scale))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func button(
        _ title: String,
        key: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 5 * scale) {
                Text(title)
                ImageButtonKey(key: key, isDimmed: false)
            }
        }
        .accessibilityLabel(title)
    }
}
