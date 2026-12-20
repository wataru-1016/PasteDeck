import PasteCore
import SwiftUI

/// パネルのルートビュー: 上部バー（検索・フィルター・ヒント）と横スクロールのカード列
struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if viewModel.isTemporaryMode {
                temporaryModeBanner
            }
            if !viewModel.markedIDs.isEmpty || viewModel.actionFeedback != nil {
                selectionBar
            }
            content
            bottomHintBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(panelBackground)
        .overlay(editorOverlay)
        .clipShape(panelShape)
        .overlay(
            panelShape.stroke(
                viewModel.isTemporaryMode ? Color.purple.opacity(0.55) : .white.opacity(0.14),
                lineWidth: viewModel.isTemporaryMode ? 1.5 : 1
            )
        )
        .onChange(of: viewModel.focusToken) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                searchFocused = true
            }
        }
    }

    private var panelShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: .init(
            topLeading: 18,
            bottomLeading: 0,
            bottomTrailing: 0,
            topTrailing: 18
        ))
    }

    private var panelBackground: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(
                colors: [Color.white.opacity(0.05), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    /// ⌘E の編集画面とクイックプレビュー。パネル内に重ねる
    /// （別ウィンドウにするとパネルが閉じてしまう）
    @ViewBuilder
    private var editorOverlay: some View {
        if viewModel.editingItem != nil {
            TextEditorOverlay(viewModel: viewModel)
        } else if viewModel.isImageEditing {
            ImageEditorOverlay(viewModel: viewModel)
        } else if viewModel.isPreviewing, let item = viewModel.selectedItem {
            QuickPreviewOverlay(item: item, viewModel: viewModel)
        }
    }

    // MARK: - 上部バー

    private var topBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.fill")
                    .foregroundStyle(Color.accentColor)
                Text("PasteDeck")
                    .font(.system(.headline, design: .rounded))
            }

            searchField

            HStack(spacing: 7) {
                kindFilterBar
                KeycapView(key: "Tab")
            }

            HStack(spacing: 7) {
                pinnedFilterChip
                // 押す前にキーが分かるよう、ボタンのすぐ横にも出す。ツールチップは
                // ポインタを合わせてからでないと読めないため並べておく
                KeycapView(key: "⇧⌘P")
            }

            temporaryModeChip

            Spacer(minLength: 8)

            Text("\(viewModel.visible.count) 件")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var temporaryModeChip: some View {
        Button {
            viewModel.toggleTemporaryMode()
        } label: {
            if viewModel.isTemporaryMode {
                Label("一時履歴", systemImage: "eye.slash.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.purple))
                    .foregroundStyle(Color.white)
            } else {
                Image(systemName: "eye.slash")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(viewModel.isTemporaryMode ? "一時履歴モードを終了して通常履歴に戻す" : "一時履歴モードを開始（通常履歴を隠してメモリ上だけに残す）")
    }

    private var temporaryModeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash.fill")
                .font(.system(size: 10, weight: .semibold))
            Text("一時履歴モード中 — 普段の履歴は隠されています（終了時に一時履歴を破棄）")
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("通常履歴に戻す") {
                viewModel.toggleTemporaryMode()
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.18)))
        }
        .foregroundStyle(Color.purple)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background(Color.purple.opacity(0.14))
    }

    private var selectionBar: some View {
        HStack(spacing: 8) {
            if let feedback = viewModel.actionFeedback {
                Text(feedback)
            } else {
                let sequential = { if case .sequential = viewModel.markedPlan { return true }; return false }()
                Text(sequential
                     ? "\(viewModel.markedIDs.count) 件選択中（↩ 順番に貼り付け / esc 解除）"
                     : "\(viewModel.markedIDs.count) 件選択中（↩ まとめて貼り付け / ⌘C コピー / esc 解除）")
            }
            Spacer(minLength: 4)
            Button("解除") { viewModel.clearMarks() }.buttonStyle(.plain)
        }
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.10))
    }

    private var bottomHintBar: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.4)
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if viewModel.isHoldSelecting {
                        Text("修飾キーを離して貼り付け　esc 中止")
                            .font(.system(size: 12, weight: .medium))
                    } else {
                        KeyHintsView(alternatePaste: viewModel.alternatePaste)
                    }
                }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("検索…", text: $viewModel.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 230)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(searchFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var kindFilterBar: some View {
        HStack(spacing: 2) {
            kindChip(kind: nil, title: "すべて", tint: .accentColor)
            ForEach(ItemKind.allCases, id: \.self) { kind in
                kindChip(kind: kind, title: kind.label, tint: kind.tint)
            }
        }
        .padding(2)
        .background(
            Capsule().fill(Color.primary.opacity(0.06))
        )
        .help("種別で絞り込み（Tab / ⇧Tab）")
    }

    private func kindChip(kind: ItemKind?, title: String, tint: Color) -> some View {
        let isSelected = viewModel.selectedKind == kind
        return Button {
            viewModel.selectKindFilter(kind)
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(isSelected ? tint : Color.clear)
                )
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var pinnedFilterChip: some View {
        Button {
            viewModel.pinnedOnly.toggle()
        } label: {
            Label("ピン留め", systemImage: "pin.fill")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(viewModel.pinnedOnly ? Color.accentColor : Color.primary.opacity(0.06))
                )
                .foregroundStyle(viewModel.pinnedOnly ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
        // 横のキーキャップだけでは「押すと何が起きるか」までは分からないため、
        // 動作の説明はツールチップに残す
        .help("ピン留めした項目だけを表示（⇧⌘P）")
    }

    // MARK: - カード列

    @ViewBuilder
    private var content: some View {
        if viewModel.visible.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        // ⌘1〜⌘9 は表示中の並びで数えるため、位置ごと渡す。
                        // 検索で絞り込むと、絞り込んだ結果の先頭が ⌘1 になる
                        ForEach(Array(viewModel.visible.enumerated()), id: \.element.id) { index, item in
                            ItemCardView(
                                item: item,
                                isSelected: item.id == viewModel.selectedID,
                                markOrder: viewModel.markOrder(for: item.id),
                                cardHeight: 214 - (viewModel.isTemporaryMode ? 24 : 0) - ((!viewModel.markedIDs.isEmpty || viewModel.actionFeedback != nil) ? 22 : 0),
                                quickPasteKey: NumberKeyRules.quickPasteLabel(forIndex: index),
                                viewModel: viewModel
                            )
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
                .onChange(of: viewModel.selectedID) {
                    guard let id = viewModel.selectedID else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        let message = PreviewRules.emptyStateMessage(
            query: viewModel.query,
            pinnedOnly: viewModel.pinnedOnly,
            kind: viewModel.selectedKind,
            isTemporaryMode: viewModel.isTemporaryMode
        )
        let hasActiveFilter = viewModel.pinnedOnly || viewModel.selectedKind != nil || !viewModel.query.isEmpty
        let iconName: String = {
            if !viewModel.query.isEmpty { return "magnifyingglass" }
            return viewModel.isTemporaryMode ? "eye.slash" : "clipboard"
        }()
        return VStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.quaternary)
            Text(message.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            if let subtitle = message.subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if hasActiveFilter {
                Button("絞り込みを解除") {
                    viewModel.query = ""
                    viewModel.pinnedOnly = false
                    viewModel.selectKindFilter(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
