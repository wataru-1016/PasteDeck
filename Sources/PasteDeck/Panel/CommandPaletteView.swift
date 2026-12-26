import PasteCore
import SwiftUI

/// コマンドパレット表示のルートビュー（通常とコンパクトの両方）。
///
/// 上に検索欄と絞り込み、左に縦リスト、右に選択中の項目の概要を並べる。
/// 開いた直後から 3 つとも出しておき、検索・⌘1〜⌘9・↑ ↓ と ↩ がそのまま使えるようにする。
/// 編集画面とクイックプレビュー（拡大プレビュー）は、下端バーと同じくダイアログ全体に重ねる。
///
/// コンパクトパレットでは、上部のアイコン・右ペイン・下端のキーヒント・行の操作ボタンを出さず、
/// 縦リストを窓の幅いっぱいに使う。どれを出すかは `PanelStyle` の性質で決める
struct CommandPaletteView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// 外観（ライト / ダーク）に合わせた配色。値は `PaletteColors` にまとめてある
    private var colors: PaletteColors { PaletteColors.resolve(colorScheme) }
    private var style: PanelStyle { viewModel.panelStyle }
    /// 設定の「パレットの大きさ」の倍率。中の部品へは `paletteScale` で渡す
    private var scale: CGFloat { viewModel.paletteScale }

    private static let cornerRadius: CGFloat = 16
    /// ガラスの土台に載せる不透明の面の角丸。土台の角丸と中心をそろえるため、間の幅の分だけ小さくする
    private static let contentCornerRadius: CGFloat = cornerRadius - PanelLayout.paletteContentInset
    /// 左の縦リストの幅。右のプレビューに残りを回す
    private static let listWidth: CGFloat = 360
    private static let horizontalPadding: CGFloat = 16

    /// 上部とキーヒントの配色。ガラスの上に直接載るときだけ、読みやすい色に替える
    private var chromeColors: PaletteColors { style.usesGlassBase ? colors.onGlass : colors }

    var body: some View {
        VStack(spacing: 0) {
            header
                .environment(\.paletteColors, chromeColors)
            contentArea
            if style.showsKeyHints {
                if !style.usesGlassBase {
                    horizontalSeparator
                }
                PanelHintBar(viewModel: viewModel)
                    .environment(\.paletteColors, chromeColors)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 色を変えるのはパレットの中身だけ。下の overlay（編集画面・拡大プレビュー）は
        // 自前の不透明なカードを持つため、ここより外に置いて従来の色のまま描かせる
        .foregroundStyle(colors.primaryText)
        .environment(\.paletteColors, colors)
        .inactiveBehindOverlay(viewModel.isShowingOverlay)
        .background(background)
        .overlay(PanelEditorOverlay(viewModel: viewModel))
        .environment(\.paletteScale, scale)
        .clipShape(shape)
        .overlay(
            shape.stroke(
                frameStrokeColor,
                lineWidth: viewModel.isTemporaryMode ? 1.5 : 1
            )
        )
        .onChange(of: viewModel.focusToken) { focusSearchField() }
        // 表示スタイルを替えた直後は、このビューが focusToken の更新より後に作られ
        // onChange が届かない。作られた時点でも検索欄へフォーカスを入れる
        .onAppear { focusSearchField() }
    }

    /// 外枠の色。ガラスは縁を自分で描くため、枠を重ねない（シークレットモードの印は残す。
    /// 「コントラストを上げる」がオンのときは、背後との境目が分かるように枠を引く）
    private var frameStrokeColor: Color {
        if viewModel.isTemporaryMode { return colors.temporaryModeText.opacity(0.7) }
        return style.usesGlassBase && !DisplayAccessibility.increasesContrast ? .clear : colors.frameStroke
    }

    /// 地の面。ガラスの土台を使わないときは、ぼかしの上にほぼ不透明の色を重ね、
    /// 背後が明るいウィンドウでも暗い壁紙でも地の明るさがほとんど変わらないようにする
    /// （下端バーの `PanelBackground` は透けたまま）
    @ViewBuilder
    private var background: some View {
        if #available(macOS 26.0, *), style.usesGlassBase {
            GlassBase(shape: shape, tint: colors.background.opacity(PaletteColors.glassTintOpacity))
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(colors.background.opacity(colors.backgroundOpacity))
            }
        }
    }

    /// 帯と、履歴・内容。ガラスの土台では、読む部分をまとめてほぼ不透明の面に載せる
    @ViewBuilder
    private var contentArea: some View {
        if style.usesGlassBase {
            VStack(spacing: 0) {
                statusBands
                flexibleContent
            }
            .modifier(ContentSurface(
                cornerRadius: Self.contentCornerRadius * scale,
                fill: colors.background.opacity(colors.backgroundOpacity),
                stroke: colors.frameStroke
            ))
            .padding(.horizontal, PanelLayout.paletteContentInset * scale)
            // キーヒントが無いときは、面の下にも左右と同じ幅のガラスを見せる
            .padding(.bottom, style.showsKeyHints ? 0 : PanelLayout.paletteContentInset * scale)
        } else {
            statusBands
            horizontalSeparator
            flexibleContent
        }
    }

    /// 一時停止・シークレットモード・複数選択の帯
    @ViewBuilder
    private var statusBands: some View {
        if viewModel.isMonitoringPaused {
            MonitoringPausedBanner(viewModel: viewModel, isCompact: style.isCompactLayout)
        }
        if viewModel.isTemporaryMode {
            TemporaryModeBanner(viewModel: viewModel, isCompact: style.isCompactLayout)
        }
        if SelectionStatusBar.isVisible(for: viewModel) {
            SelectionStatusBar(viewModel: viewModel, isCompact: style.isCompactLayout)
        }
    }

    /// 帯が増えた分はここが縮んで吸収する。窓の高さは変えない
    private var flexibleContent: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 区切り線。システムの `Divider` は透けた地を前提にした薄さのため、地に合わせた色で引く
    private var horizontalSeparator: some View {
        Rectangle()
            .fill(colors.separator)
            .frame(height: PanelLayout.paletteSeparatorThickness)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.cornerRadius * scale, style: .continuous)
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

    // MARK: - 上部（検索と絞り込みの 2 段）

    private var header: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            HStack(spacing: 10 * scale) {
                if style.showsHeaderIcon {
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 13 * scale))
                        .foregroundStyle(colors.accent)
                }
                PanelSearchField(query: $viewModel.query, focus: $searchFocused, width: nil)
                if style.showsVisibleCount {
                    VisibleCountLabel(viewModel: viewModel)
                }
            }

            HStack(spacing: 7 * scale) {
                // キーの表示を省いても、Tab と ⇧⌘P は PanelController が受けるので効く
                KindFilterBar(viewModel: viewModel, showsKeyHint: style.showsFilterKeycaps)
                if style.compactsTemporaryModeChip {
                    // コンパクトでは、ピンとシークレットモードのチップ（どちらもアイコンだけ）を
                    // 並べて段の右端へ寄せる。文字を出さないのは、段を窓の幅に収めるため
                    Spacer(minLength: 0)
                    PinnedFilterChip(viewModel: viewModel, showsTitle: style.showsPinnedChipTitle)
                    TemporaryModeChip(viewModel: viewModel, showsTitle: false)
                } else {
                    // 左は種別の絞り込み、右はピン留めとシークレットモードの切り替え。
                    // 押す前にキーが分かるよう、キーをチップの中に薄い文字で添える
                    Spacer(minLength: 8 * scale)
                    PinnedFilterChip(
                        viewModel: viewModel,
                        showsTitle: style.showsPinnedChipTitle,
                        showsKeyHint: style.showsFilterKeycaps
                    )
                    TemporaryModeChip(viewModel: viewModel, showsKeyHint: style.showsFilterKeycaps)
                }
            }
        }
        .padding(
            .horizontal,
            (style.isCompactLayout ? PanelLayout.compactHeaderHorizontalPadding : Self.horizontalPadding) * scale
        )
        .padding(.top, 14 * scale)
        .padding(.bottom, 10 * scale)
        // コンパクトでは窓の高さを「上部 + リスト 5 行ぶん」で計算しているため、上部の高さを固定する
        .frame(height: style.isCompactLayout ? PanelLayout.compactHeaderHeight * scale : nil)
    }

    // MARK: - 縦リストとプレビュー

    @ViewBuilder
    private var content: some View {
        if viewModel.visible.isEmpty {
            PanelEmptyState(viewModel: viewModel, isCompact: style.isCompactLayout)
        } else if style.showsPreviewPane {
            HStack(spacing: 0) {
                itemList
                    .frame(width: Self.listWidth * scale)
                Rectangle()
                    .fill(colors.separator)
                    .frame(width: PanelLayout.paletteSeparatorThickness)
                previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            // 右ペインを出さないときは、ビューごと作らない（選び直すたびの読み込みも走らない）
            itemList
        }
    }

    private var itemList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: PanelLayout.paletteRowSpacing * scale) {
                    // ⌘1〜⌘9 は表示中の並びで数えるため、位置ごと渡す。
                    // 検索で絞り込むと、絞り込んだ結果の先頭が ⌘1 になる
                    ForEach(Array(viewModel.visible.enumerated()), id: \.element.id) { index, item in
                        PaletteItemRow(
                            item: item,
                            isSelected: item.id == viewModel.selectedID,
                            markOrder: viewModel.markOrder(for: item.id),
                            quickPasteKey: NumberKeyRules.quickPasteLabel(forIndex: index),
                            viewModel: viewModel
                        )
                        .id(item.id)
                    }
                }
                .padding(PanelLayout.paletteListPadding * scale)
            }
            .onChange(of: viewModel.selectedID) {
                guard let id = viewModel.selectedID else { return }
                // 位置を指定しないと、選んだ行が見える最小限だけ動かす
                withAnimation(DisplayAccessibility.motion(.easeOut(duration: 0.12))) {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    @ViewBuilder
    private var previewPane: some View {
        if let item = viewModel.selectedItem {
            PalettePreviewPane(item: item, viewModel: viewModel)
        } else {
            Text("項目を選ぶとここに内容が出ます")
                .font(.caption(scale: scale))
                .foregroundStyle(colors.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
