import PasteCore
import SwiftUI

/// パネルのルートビュー。表示スタイルに合わせて、下端バーとコマンドパレット（通常・コンパクト）を出し分ける
struct PanelRootView: View {
    @ObservedObject var viewModel: PanelViewModel

    var body: some View {
        switch viewModel.panelStyle {
        case .bottomBar:
            PanelView(viewModel: viewModel)
        case .commandPalette, .compactPalette:
            // コンパクトパレットは同じビューを、右ペインやキーヒントを除いた形で使う
            CommandPaletteView(viewModel: viewModel)
        }
    }
}

/// 下端バーの表示: 上部バー（検索・フィルター・ヒント）と横スクロールのカード列
struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if viewModel.isTemporaryMode {
                TemporaryModeBanner(viewModel: viewModel)
            }
            if SelectionStatusBar.isVisible(for: viewModel) {
                SelectionStatusBar(viewModel: viewModel)
            }
            content
            PanelHintBar(viewModel: viewModel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PanelBackground())
        .overlay(PanelEditorOverlay(viewModel: viewModel))
        .clipShape(panelShape)
        .overlay(
            panelShape.stroke(
                viewModel.isTemporaryMode ? Color.purple.opacity(0.55) : .white.opacity(0.14),
                lineWidth: viewModel.isTemporaryMode ? 1.5 : 1
            )
        )
        .onChange(of: viewModel.focusToken) { focusSearchField() }
        // 表示スタイルを替えた直後は、このビューが focusToken の更新より後に作られ
        // onChange が届かない。作られた時点でも検索欄へフォーカスを入れる
        .onAppear { focusSearchField() }
    }

    private func focusSearchField() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            // 編集画面が開いていれば、そちらの入力欄が自分でフォーカスを取る。
            // スタイルを替えた直後に ⌘C 2 回押しで開いたときなど、ここが後から走ると
            // 打った文字が裏の検索欄へ入ってしまう
            guard !viewModel.isEditing else { return }
            searchFocused = true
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

    // MARK: - 上部バー

    private var topBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.fill")
                    .foregroundStyle(Color.accentColor)
                Text("PasteDeck")
                    .font(.system(.headline, design: .rounded))
            }

            PanelSearchField(query: $viewModel.query, focus: $searchFocused, width: 230)

            HStack(spacing: 7) {
                KindFilterBar(viewModel: viewModel)
                KeycapView(key: "Tab")
            }

            HStack(spacing: 7) {
                PinnedFilterChip(viewModel: viewModel)
                // 押す前にキーが分かるよう、ボタンのすぐ横にも出す。ツールチップは
                // ポインタを合わせてからでないと読めないため並べておく
                KeycapView(key: "⇧⌘P")
            }

            TemporaryModeChip(viewModel: viewModel)

            Spacer(minLength: 8)

            VisibleCountLabel(viewModel: viewModel)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - カード列

    @ViewBuilder
    private var content: some View {
        if viewModel.visible.isEmpty {
            PanelEmptyState(viewModel: viewModel)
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
                                cardHeight: 214 - (viewModel.isTemporaryMode ? 24 : 0) - (SelectionStatusBar.isVisible(for: viewModel) ? 22 : 0),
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
}
