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

    @StateObject private var loader = ItemPreviewLoader()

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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            header
            Divider().opacity(0.5)
            ItemPreviewBody(item: item, loader: loader, layout: .full)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.5)
            footer
        }
        .padding(18)
        .frame(maxWidth: 960, maxHeight: .infinity)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }

    // MARK: - ヘッダー

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIconProvider.icon(forBundleID: item.sourceAppBundleID))
                .resizable()
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.sourceAppName ?? "不明なアプリ")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    ItemKindBadge(kind: item.kind)

                    if item.kind == .text, loader.hasDecoration {
                        DecorationBadge()
                    }
                }

                Text(ItemPreviewMeta.summary(for: item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            if let index = viewModel.selectedIndex {
                HStack(spacing: 6) {
                    Button {
                        viewModel.moveSelection(-1)
                    } label: {
                        Image(systemName: previousSymbolName)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(index <= 0)
                    .help("前の項目（\(viewModel.panelStyle.previousKeyLabel)）")

                    Text("\(index + 1) / \(viewModel.visible.count)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 48)

                    Button {
                        viewModel.moveSelection(1)
                    } label: {
                        Image(systemName: nextSymbolName)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(index >= viewModel.visible.count - 1)
                    .help("次の項目（\(viewModel.panelStyle.nextKeyLabel)）")
                }
            }

            Button {
                viewModel.togglePin(item)
            } label: {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(item.isPinned ? "ピンを外す（⌘P）" : "ピン留め（⌘P）")

            Button {
                viewModel.endPreview()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("閉じる（Space / esc）")
        }
    }

    // MARK: - フッター

    private var footer: some View {
        HStack(spacing: 12) {
            Text(viewModel.actionFeedback ?? footerHints)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 12)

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
    }

    /// 前後の項目へ移るボタンの矢印。並びの向き（横か縦か）に合わせる
    private var previousSymbolName: String {
        viewModel.panelStyle == .commandPalette ? "chevron.up" : "chevron.left"
    }

    private var nextSymbolName: String {
        viewModel.panelStyle == .commandPalette ? "chevron.down" : "chevron.right"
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
