import PasteCore
import SwiftUI

/// パネルのルートビュー。表示スタイルに合わせて、下端バーとコマンドパレット（通常・コンパクト）を出し分ける
struct PanelRootView: View {
    @ObservedObject var viewModel: PanelViewModel

    var body: some View {
        Group {
            switch viewModel.panelStyle {
            case .bottomBar:
                PanelView(viewModel: viewModel)
            case .commandPalette, .compactPalette:
                // コンパクトパレットは同じビューを、右ペインやキーヒントを除いた形で使う
                CommandPaletteView(viewModel: viewModel)
            }
        }
        .onChange(of: viewModel.selectedID) { SelectionAnnouncer.announce(viewModel.selectedItem) }
    }
}

/// 下端バーの表示: 上部バー（検索・フィルター・ヒント）と横スクロールのカード列
struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// 上部・カード列・帯に共通の左右の余白
    private static let horizontalPadding: CGFloat = 20
    private static let bandCornerRadius: CGFloat = 8

    private var colors: PaletteColors { PaletteColors.resolve(colorScheme) }
    private var usesGlassBase: Bool { viewModel.panelStyle.usesGlassBase }
    /// ガラスの上に直接載せる部品の配色。ガラスを使わないときは nil にして、従来の色で描かせる
    private var chromeColors: PaletteColors? { usesGlassBase ? colors.onGlass : nil }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .environment(\.paletteColors, chromeColors)
            statusBands
            content
            PanelHintBar(viewModel: viewModel)
                .environment(\.paletteColors, chromeColors)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .inactiveBehindOverlay(viewModel.isShowingOverlay)
        .background(background)
        .overlay(PanelEditorOverlay(viewModel: viewModel))
        .clipShape(panelShape)
        .overlay(
            panelShape.stroke(
                frameStrokeColor,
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

    /// 外枠の色。ガラスは縁を自分で描くため、枠を重ねない（シークレットモードの印は残す。
    /// 「コントラストを上げる」がオンのときは、背後との境目が分かるように枠を引く）
    private var frameStrokeColor: Color {
        if viewModel.isTemporaryMode { return Color.purple.opacity(0.55) }
        if DisplayAccessibility.increasesContrast { return colors.frameStroke }
        return usesGlassBase ? .clear : .white.opacity(0.14)
    }

    @ViewBuilder
    private var background: some View {
        if #available(macOS 26.0, *), usesGlassBase {
            GlassBase(shape: panelShape, tint: colors.background.opacity(PaletteColors.glassTintOpacity))
        } else {
            PanelBackground()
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

    // MARK: - 帯

    /// 一時停止・シークレットモード・複数選択の帯。文字に色が付いていてガラスの上では読みにくいため、
    /// ガラスの土台では、カード列と幅をそろえた不透明の面に載せる
    @ViewBuilder
    private var statusBands: some View {
        if !usesGlassBase {
            bands
        } else if viewModel.isMonitoringPaused || viewModel.isTemporaryMode || SelectionStatusBar.isVisible(for: viewModel) {
            VStack(spacing: 0) { bands }
                .environment(\.paletteColors, colors)
                .modifier(ContentSurface(
                    cornerRadius: Self.bandCornerRadius,
                    fill: colors.background.opacity(colors.backgroundOpacity),
                    stroke: colors.frameStroke
                ))
                .padding(.horizontal, Self.horizontalPadding)
        }
    }

    @ViewBuilder
    private var bands: some View {
        if viewModel.isMonitoringPaused {
            MonitoringPausedBanner(viewModel: viewModel)
        }
        if viewModel.isTemporaryMode {
            TemporaryModeBanner(viewModel: viewModel)
        }
        if SelectionStatusBar.isVisible(for: viewModel) {
            SelectionStatusBar(viewModel: viewModel)
        }
    }

    // MARK: - 上部バー

    private var topBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "square.stack.fill")
                    .foregroundStyle(chromeColors?.accent ?? Color.accentColor)
                Text("PasteDeck")
                    .font(.system(.headline, design: .rounded))
            }

            PanelSearchField(query: $viewModel.query, focus: $searchFocused, width: 230)

            // 押す前にキーが分かるよう、キーをチップの中に薄い文字で添える。ツールチップは
            // ポインタを合わせてからでないと読めないため
            KindFilterBar(viewModel: viewModel, showsKeyHint: true)

            PinnedFilterChip(viewModel: viewModel, showsKeyHint: true)

            TemporaryModeChip(viewModel: viewModel, showsKeyHint: true)

            Spacer(minLength: 8)

            VisibleCountLabel(viewModel: viewModel)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - カード列

    /// 帯を出している分だけカードを低くする
    private var cardHeight: CGFloat {
        214
            - (viewModel.isMonitoringPaused ? 24 : 0)
            - (viewModel.isTemporaryMode ? 24 : 0)
            - (SelectionStatusBar.isVisible(for: viewModel) ? 22 : 0)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.visible.isEmpty {
            PanelEmptyState(viewModel: viewModel)
                .environment(\.paletteColors, chromeColors)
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
                                cardHeight: cardHeight,
                                quickPasteKey: NumberKeyRules.quickPasteLabel(forIndex: index),
                                viewModel: viewModel
                            )
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, Self.horizontalPadding)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
                .onChange(of: viewModel.selectedID) {
                    guard let id = viewModel.selectedID else { return }
                    withAnimation(DisplayAccessibility.motion(.easeOut(duration: 0.15))) {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
    }
}
