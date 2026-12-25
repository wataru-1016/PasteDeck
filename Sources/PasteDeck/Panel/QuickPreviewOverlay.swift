import AppKit
import PasteCore
import SwiftUI

/// Space / ⌘Y のクイックプレビュー画面。
///
/// `TextEditorOverlay` / `ImageEditorOverlay` と同じビジュアル言語でパネル内に重ねる。
/// コマンドパレットでは右ペインの概要を大きく広げる「拡大プレビュー」として使う。
/// キー操作は `PanelController.handlePreviewKey(_:modifiers:)` が担当する。
struct QuickPreviewOverlay: View {
    let item: ClipboardItem
    @ObservedObject var viewModel: PanelViewModel

    /// 右上のアイコンボタンの、アイコンを置く枠の一辺。macOS 26 以降の見た目ではボタンの高さが
    /// 中身で決まるため、枠をそろえないと記号ごとに高さが変わる
    private static let headerIconSide: CGFloat = 16

    @StateObject private var loader = ItemPreviewLoader()
    @Environment(\.paletteScale) private var scale

    private var canEdit: Bool { ItemPreviewMeta.canEdit(item) }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.5))
                .contentShape(Rectangle())
                .onTapGesture { viewModel.endPreview() }

            previewCard
        }
        // 項目が替わると id と contentHash の両方が変わる。別々に見張ると
        // 1 回の切り替えで 2 回読み込むため、組にして 1 か所で見る（表示時にも 1 回走る）
        .task(id: "\(item.id.uuidString)|\(item.contentHash)") { loadContent() }
    }

    private var previewCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
        return VStack(alignment: .leading, spacing: 12 * scale) {
            header
            Divider().opacity(0.5)
            ItemPreviewBody(item: item, loader: loader, layout: .full)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.5)
            footer
        }
        .padding(18 * scale)
        .frame(maxWidth: 960 * scale, maxHeight: .infinity)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .padding(.horizontal, 28 * scale)
        .padding(.vertical, 18 * scale)
    }

    // MARK: - ヘッダー

    private var header: some View {
        HStack(spacing: 10 * scale) {
            Image(nsImage: AppIconProvider.icon(forBundleID: item.sourceAppBundleID))
                .resizable()
                .frame(width: 22 * scale, height: 22 * scale)

            VStack(alignment: .leading, spacing: 2 * scale) {
                HStack(spacing: 8 * scale) {
                    Text(item.sourceAppName ?? "不明なアプリ")
                        .font(.system(size: 14 * scale, weight: .semibold))
                        .lineLimit(1)

                    ItemKindBadge(kind: item.kind)

                    if item.kind == .text, loader.hasDecoration {
                        DecorationBadge()
                    }
                }

                Text(ItemPreviewMeta.summary(for: item))
                    .font(.caption(scale: scale))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12 * scale)

            if let index = viewModel.selectedIndex {
                HStack(spacing: 6 * scale) {
                    Button {
                        viewModel.moveSelection(-1)
                    } label: {
                        Image(systemName: previousSymbolName)
                            .font(.system(size: 11 * scale, weight: .semibold))
                            .frame(width: Self.headerIconSide * scale, height: Self.headerIconSide * scale)
                    }
                    .buttonStyle(.bordered)
                    .scaledControl(.small, scale: scale)
                    .disabled(index <= 0)
                    .help("前の項目（\(viewModel.panelStyle.previousKeyLabel)）")

                    Text("\(index + 1) / \(viewModel.visible.count)")
                        .font(.caption(scale: scale).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 48 * scale)

                    Button {
                        viewModel.moveSelection(1)
                    } label: {
                        Image(systemName: nextSymbolName)
                            .font(.system(size: 11 * scale, weight: .semibold))
                            .frame(width: Self.headerIconSide * scale, height: Self.headerIconSide * scale)
                    }
                    .buttonStyle(.bordered)
                    .scaledControl(.small, scale: scale)
                    .disabled(index >= viewModel.visible.count - 1)
                    .help("次の項目（\(viewModel.panelStyle.nextKeyLabel)）")
                }
            }

            Button {
                viewModel.togglePin(item)
            } label: {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
                    .frame(width: Self.headerIconSide * scale, height: Self.headerIconSide * scale)
            }
            .buttonStyle(.bordered)
            .scaledControl(.small, scale: scale)
            .help(item.isPinned ? "ピンを外す（⌘P）" : "ピン留め（⌘P）")

            Button {
                viewModel.endPreview()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11 * scale, weight: .semibold))
                    .frame(width: Self.headerIconSide * scale, height: Self.headerIconSide * scale)
            }
            .buttonStyle(.bordered)
            .scaledControl(.small, scale: scale)
            .help("閉じる（Space / esc）")
        }
    }

    // MARK: - フッター

    private var footer: some View {
        HStack(spacing: 12 * scale) {
            Text(viewModel.actionFeedback ?? footerHints)
                .font(.caption(scale: scale))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 12 * scale)

            Button("閉じる") {
                viewModel.endPreview()
            }

            if canEdit {
                Button("編集") {
                    viewModel.beginEditingSelected()
                }
            }

            Button("コピー") { viewModel.copySelected(alternate: false) }
                .help("コピー（⌥↩）")

            Button("貼り付け") {
                viewModel.activateSelected(alternate: false)
            }
            .buttonStyle(.borderedProminent)
        }
        .scaledControl(scale: scale)
    }

    /// 前後の項目へ移るボタンの矢印。並びの向き（横か縦か）に合わせる
    private var previousSymbolName: String {
        viewModel.panelStyle.isVerticalList ? "chevron.up" : "chevron.left"
    }

    private var nextSymbolName: String {
        viewModel.panelStyle.isVerticalList ? "chevron.down" : "chevron.right"
    }

    private var footerHints: String {
        let alternateLabel = viewModel.alternatePaste == .plainText ? "プレーン" : "ファイル"
        var parts = ["\(viewModel.panelStyle.moveKeysLabel) 切替", "↩ 貼り付け", "⌥↩ コピー", "⇧↩ \(alternateLabel)"]
        if canEdit {
            parts.append("⌘E 編集")
        }
        parts.append("Space / esc 閉じる")
        return parts.joined(separator: "　")
    }

    // MARK: - 読み込み

    private func loadContent() {
        loader.load(item, flavorReader: viewModel.store.flavorReader)
    }
}
