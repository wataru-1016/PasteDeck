import PasteCore
import SwiftUI

// 下端バーとコマンドパレットの両方で使う部品。
// 表示スタイルが 2 つあるため、操作や表示を足すときに片方だけ直し忘れないよう、
// 見た目の配置以外はここへ寄せて共有する

// MARK: - 上部の操作部品

/// 検索欄。フォーカスの持ち主はルートビュー側（`focusToken` で入れ直すため）
struct PanelSearchField: View {
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    /// nil なら与えられた幅いっぱいに広げる
    let width: CGFloat?
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    private static let clearButtonSize: CGFloat = 14
    private static let clearButtonHitOutset: CGFloat = 5

    var body: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12 * scale, weight: .medium))
                .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
            TextField("履歴と画像内の文字を検索", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13 * scale))
                .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary))
                .focused(focus)
            if !query.isEmpty { clearButton }
        }
        .padding(.horizontal, 10 * scale)
        .padding(.vertical, 6 * scale)
        .frame(width: width.map { $0 * scale })
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .fill(palette?.searchFill ?? Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .stroke(strokeColor, lineWidth: 1)
        )
    }

    /// 打った文字を一度に消すボタン。押せる範囲だけを `clearButtonHitOutset` の分広げ、
    /// 並びの上での大きさは変えない（欄の高さが、文字を打った途端に変わらないように）
    private var clearButton: some View {
        Button {
            query = ""
            // ボタンへフォーカスが移っていても、続けて打てるように欄へ戻す
            focus.wrappedValue = true
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12 * scale))
                .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
                .frame(width: Self.clearButtonSize * scale, height: Self.clearButtonSize * scale)
                .padding(Self.clearButtonHitOutset * scale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-Self.clearButtonHitOutset * scale)
        .help("検索の文字を消す")
        .accessibilityLabel("検索の文字を消す")
    }

    private var strokeColor: Color {
        if focus.wrappedValue { return (palette?.accent ?? Color.accentColor).opacity(0.6) }
        return palette?.searchStroke ?? Color.primary.opacity(0.08)
    }
}

/// 種別フィルター（すべて / テキスト / リンク / 画像 / ファイル）
struct KindFilterBar: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 切り替えのキー（Tab）を、チップの並びのすぐ右に薄い文字で添えるか。
    /// 並びの中に入れると種別の 1 つに見えるため、外に置く。枠は付けない
    /// （押せないキーの表示に枠を付けると、隣のチップより目立ってボタンに見える）
    var showsKeyHint = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        HStack(spacing: 7 * scale) {
            HStack(spacing: 2 * scale) {
                kindChip(kind: nil, title: "すべて", tint: palette?.accent ?? .accentColor)
                ForEach(ItemKind.allCases, id: \.self) { kind in
                    kindChip(kind: kind, title: kind.label, tint: palette?.tint(for: kind) ?? kind.tint)
                }
            }
            .padding(2 * scale)
            .background(
                Capsule().fill(palette?.controlFill ?? Color.primary.opacity(0.06))
            )
            if showsKeyHint {
                KeycapView(key: KeyboardNavigation.kindFilterKey, fontSize: 10, isFramed: false)
                    .accessibilityHidden(true)
            }
        }
        .help("種別で絞り込み（\(KeyboardNavigation.kindFilterKey) / \(KeyboardNavigation.reverseKindFilterKey)）")
    }

    private func kindChip(kind: ItemKind?, title: String, tint: Color) -> some View {
        let isSelected = viewModel.selectedKind == kind
        return Button {
            viewModel.selectKindFilter(kind)
        } label: {
            Text(title)
                .font(.caption(scale: scale).weight(.medium))
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 4 * scale)
                .background(
                    Capsule().fill(isSelected ? tint : Color.clear)
                )
                .foregroundStyle(isSelected ? (palette?.onTintText ?? Color.white) : (palette?.secondaryText ?? Color.readableSecondary))
        }
        .buttonStyle(.plain)
        .fixedSize()
        // 選択中かどうかは色でしか示していないため、読み上げにも伝える
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// ピン留めした項目だけに絞り込むチップ
struct PinnedFilterChip: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 「ピン留め」の文字を出すか。コンパクトパレットは幅を詰めるためアイコンだけにする
    var showsTitle = true
    /// 切り替えのキー（⇧⌘P）を、チップの中に薄い文字で添えるか
    var showsKeyHint = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        Button {
            viewModel.pinnedOnly.toggle()
        } label: {
            HStack(spacing: 6 * scale) {
            // アイコンと文字を HStack の要素として並べ、隣のキー表示と同じく縦の中央で揃える。
            // Label にすると、アイコンと文字の組が文字の基準線で揃うため、文字が中央より下に寄る。
            // シークレットモードのチップと同じ組み方にする
            Image(systemName: "pin.fill")
            if showsTitle {
                Text("ピン留め")
            }
            if showsKeyHint {
                // 絞り込み中はチップが色付きになるので、その上で読める色にする
                KeycapView(
                    key: "⇧⌘P",
                    fontSize: 10,
                    isFramed: false,
                    color: viewModel.pinnedOnly ? (palette?.onTintText ?? Color.white).opacity(0.8) : nil
                )
                .accessibilityHidden(true)
            }
            }
                .font(.caption(scale: scale).weight(.medium))
                .padding(.horizontal, 10 * scale)
                .padding(.vertical, 5 * scale)
                .background(
                    Capsule().fill(viewModel.pinnedOnly
                                   ? (palette?.accent ?? Color.accentColor)
                                   : (palette?.controlFill ?? Color.primary.opacity(0.06)))
                )
                .foregroundStyle(viewModel.pinnedOnly
                                 ? (palette?.onTintText ?? Color.white)
                                 : (palette?.secondaryText ?? Color.readableSecondary))
        }
        .buttonStyle(.plain)
        // アイコンだけのときも、読み上げで何のボタンか分かるようにする
        .accessibilityLabel("ピン留め")
        .accessibilityValue(viewModel.pinnedOnly ? "オン" : "オフ")
        // キーの表示だけでは「押すと何が起きるか」までは分からないため、
        // 動作の説明はツールチップに残す
        .help("ピン留めした項目だけを表示（⇧⌘P）")
    }
}

/// シークレットモードの切り替えチップ
struct TemporaryModeChip: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 「シークレット」の文字を出すか。コンパクトパレットは幅を詰めるためアイコンだけにする
    var showsTitle = true
    /// 切り替えのキーを、チップの中に薄い文字で添えるか
    var showsKeyHint = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        let isOn = viewModel.isTemporaryMode
        return Button {
            viewModel.toggleTemporaryMode()
        } label: {
            HStack(spacing: 6 * scale) {
                SecretModeIcon(size: 12 * scale)
                if showsTitle {
                    Text("シークレット")
                }
                // キーは設定で変えられる。登録できていないときは出さない
                if showsKeyHint, let key = viewModel.secretModeShortcutLabel?() {
                    // モード中はチップが色付きになるので、その上で読める色にする
                    KeycapView(
                        key: key,
                        fontSize: 10,
                        isFramed: false,
                        color: isOn ? (palette?.onTintText ?? Color.white).opacity(0.8) : nil
                    )
                }
            }
                .font(.caption(scale: scale).weight(isOn ? .semibold : .medium))
                .padding(.horizontal, 10 * scale)
                .padding(.vertical, 5 * scale)
                .background(
                    Capsule().fill(isOn
                                   ? (palette?.temporaryModeText ?? Color.purple)
                                   : (palette?.controlFill ?? Color.primary.opacity(0.06)))
                )
                .foregroundStyle(isOn
                                 ? (palette?.onTintText ?? Color.white)
                                 : (palette?.secondaryText ?? Color.readableSecondary))
        }
        .buttonStyle(.plain)
        .fixedSize()
        // アイコンだけのときも、読み上げで何のボタンか分かるようにする
        .accessibilityLabel("シークレットモード")
        .accessibilityValue(isOn ? "オン" : "オフ")
        .help(isOn ? "シークレットモードを終了して通常履歴に戻す" : "シークレットモードを開始（通常履歴を隠してメモリ上だけに残す）")
    }
}

/// 表示中の件数
struct VisibleCountLabel: View {
    @ObservedObject var viewModel: PanelViewModel
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        Text("\(viewModel.visible.count) 件")
            .font(.system(size: 13 * scale, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
            .fixedSize()
    }
}

// MARK: - 帯

/// シークレットモード中であることを知らせる帯
struct TemporaryModeBanner: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 狭い窓（コンパクトパレット）か。短い文にし、それでも足りなければ文の末尾を省略して
    /// 「通常履歴に戻す」ボタンを潰さない（ほかの表示は幅が足りているため、従来の文と並べ方のまま）
    var isCompact = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        HStack(spacing: 8 * scale) {
            SecretModeIcon(size: 12 * scale)
            Text(isCompact
                 ? "シークレットモード中（終了時に破棄）"
                 : "シークレットモード中 — 普段の履歴は隠されています（終了時にシークレット履歴を破棄）")
                .font(.caption(scale: scale).weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 8 * scale)
            Button("通常履歴に戻す") {
                viewModel.toggleTemporaryMode()
            }
            .buttonStyle(.plain)
            .font(.caption(scale: scale).weight(.semibold))
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 2 * scale)
            .background(Capsule().fill(palette?.controlFill ?? Color.white.opacity(0.18)))
            .fixedSize(horizontal: isCompact, vertical: false)
            .layoutPriority(isCompact ? 1 : 0)
        }
        .foregroundStyle(palette?.temporaryModeText ?? Color.purple)
        .padding(.horizontal, 20 * scale)
        .padding(.vertical, 4 * scale)
        .background(palette?.temporaryModeFill ?? Color.purple.opacity(0.14))
    }
}

/// 監視を一時停止中であることを知らせる帯
struct MonitoringPausedBanner: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 狭い窓（コンパクトパレット）か。`TemporaryModeBanner` と同じ理由で短い文にする
    var isCompact = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        HStack(spacing: 8 * scale) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 12 * scale))
                .foregroundStyle(palette?.imageTint ?? Color.orange)
                .accessibilityHidden(true)
            Text(isCompact ? "監視を一時停止中" : "監視を一時停止中 — コピーしても履歴に残りません")
                .font(.caption(scale: scale).weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 8 * scale)
            Button("再開") { viewModel.resumeMonitoring() }
                .buttonStyle(.plain)
                .font(.caption(scale: scale).weight(.semibold))
                .padding(.horizontal, 8 * scale)
                .padding(.vertical, 2 * scale)
                .background(Capsule().fill(palette?.controlFill ?? Color.primary.opacity(0.08)))
                .fixedSize()
                .accessibilityLabel("監視を再開")
        }
        .padding(.horizontal, 20 * scale)
        .padding(.vertical, 4 * scale)
        .background((palette?.imageTint ?? Color.orange).opacity(0.12))
    }
}

/// 複数選択の件数と、まとめ操作の結果を出す帯
struct SelectionStatusBar: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 狭い窓（コンパクトパレット）か。長い案内は短い文にし、それでも足りなければ文の末尾を
    /// 省略して「解除」ボタンを潰さない
    var isCompact = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    /// 出すべき内容があるか。ルートビューが帯ごと出し入れするのに使う
    static func isVisible(for viewModel: PanelViewModel) -> Bool {
        !viewModel.markedIDs.isEmpty || viewModel.actionFeedback != nil
    }

    var body: some View {
        HStack(spacing: 8 * scale) {
            if let feedback = viewModel.actionFeedback {
                Text(isCompact && feedback == PanelViewModel.mixedCopyFeedback
                     ? PanelViewModel.mixedCopyFeedbackShort
                     : feedback)
            } else {
                let sequential = { if case .sequential = viewModel.markedPlan { return true }; return false }()
                Text(sequential
                     ? "\(viewModel.markedIDs.count) 件選択中（↩ 順番に貼り付け / esc 解除）"
                     : "\(viewModel.markedIDs.count) 件選択中（↩ まとめて貼り付け / ⌘C コピー / esc 解除）")
            }
            Spacer(minLength: 4 * scale)
            // 案内だけが出ているときは、解除するものが無い
            Button(viewModel.markedIDs.isEmpty ? "閉じる" : "解除") { viewModel.clearMarks() }
                .buttonStyle(.plain)
                .fixedSize(horizontal: isCompact, vertical: false)
                .layoutPriority(isCompact ? 1 : 0)
        }
        .font(.caption(scale: scale))
        .lineLimit(1)
        .padding(.horizontal, 20 * scale)
        .padding(.vertical, 3 * scale)
        .background(palette?.selectionBarFill ?? Color.accentColor.opacity(0.10))
    }
}

/// 下端のキーヒント。片手ホールド選択の間は離し方の案内に替える
struct PanelHintBar: View {
    @ObservedObject var viewModel: PanelViewModel
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        VStack(spacing: 0) {
            // コマンドパレットは地に合わせた色の区切り線を自前で引き、ガラスの土台では
            // 不透明の面やカードとの境目で分かるため、ここでは出さない
            if palette == nil {
                Divider()
                    .opacity(0.4)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if viewModel.isHoldSelecting {
                        Text("修飾キーを離して貼り付け　esc 中止")
                            .font(.system(size: 12 * scale, weight: .medium))
                    } else {
                        KeyHintsView(
                            alternatePaste: viewModel.alternatePaste,
                            style: viewModel.panelStyle,
                            canUndoDelete: viewModel.canUndoDelete,
                            canEdit: viewModel.canEditSelected,
                            canRecognizeText: viewModel.canRecognizeSelected
                        )
                    }
                }
                    .padding(.horizontal, 20 * scale)
                    .padding(.vertical, 8 * scale)
            }
        }
    }
}

// MARK: - 空の状態と重ねる画面

/// 表示できる履歴が無いときの案内
struct PanelEmptyState: View {
    @ObservedObject var viewModel: PanelViewModel
    /// 小さな窓（コンパクトパレット）か。長い検索語で題が折り返しても、
    /// 中央にそろえて 2 行までに抑え、リストの高さからはみ出さないようにする
    var isCompact = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    var body: some View {
        let message = PreviewRules.emptyStateMessage(
            query: viewModel.query,
            pinnedOnly: viewModel.pinnedOnly,
            kind: viewModel.selectedKind,
            isTemporaryMode: viewModel.isTemporaryMode
        )
        let hasActiveFilter = viewModel.pinnedOnly || viewModel.selectedKind != nil || !viewModel.query.isEmpty
        let showsSecretModeIcon = viewModel.query.isEmpty && viewModel.isTemporaryMode
        let iconName = viewModel.query.isEmpty ? "clipboard" : "magnifyingglass"
        return VStack(spacing: 10 * scale) {
            Group {
                if showsSecretModeIcon {
                    SecretModeIcon(size: 38 * scale)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 34 * scale, weight: .light))
                }
            }
                .foregroundStyle(paletteStyle(palette?.secondaryText, else: .quaternary))
            Text(message.title)
                .font(.system(size: 14 * scale, weight: .medium))
                .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
                .multilineTextAlignment(isCompact ? .center : .leading)
                .lineLimit(isCompact ? 2 : nil)
                .padding(.horizontal, isCompact ? 16 * scale : 0)
            if let subtitle = message.subtitle {
                Text(subtitle)
                    .font(.caption(scale: scale))
                    .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
            }
            if hasActiveFilter {
                Button("絞り込みを解除") {
                    viewModel.query = ""
                    viewModel.pinnedOnly = false
                    viewModel.selectKindFilter(nil)
                }
                .buttonStyle(.bordered)
                .scaledControl(.small, scale: scale)
                .padding(.top, 2 * scale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// ⌘E の編集画面とクイックプレビュー。パネル全体に重ねる
/// （別ウィンドウにするとパネルが閉じてしまう）
struct PanelEditorOverlay: View {
    @ObservedObject var viewModel: PanelViewModel

    var body: some View {
        ZStack {
            currentOverlay
                .accessibilityHidden(viewModel.isConfirmingDiscard)
            if viewModel.isConfirmingDiscard {
                DiscardConfirmation(viewModel: viewModel)
            }
        }
    }

    @ViewBuilder
    private var currentOverlay: some View {
        if viewModel.editingItem != nil {
            TextEditorOverlay(viewModel: viewModel)
        } else if viewModel.isImageEditing {
            ImageEditorOverlay(viewModel: viewModel, editor: viewModel.imageEditor)
        } else if viewModel.isPreviewing, let item = viewModel.selectedItem {
            QuickPreviewOverlay(item: item, viewModel: viewModel)
        }
    }
}

/// 下端バーの地の面。ガラスの土台を使えない macOS 26 より前で敷く
struct PanelBackground: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(
                colors: [Color.white.opacity(0.05), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - 履歴 1 件分の操作

/// カードと行に共通のマウス操作（クリックで選択、⌘クリックで複数選択、
/// ダブルクリックで貼り付け、掴んでドラッグで書き出し）
private struct ItemInteractions: ViewModifier {
    /// ここまで動かしたらドラッグと見なす。小さすぎると、
    /// 選ぼうとしたクリックの手ぶれで項目が飛び出してしまう
    private static let dragThreshold: CGFloat = 8

    let item: ClipboardItem
    let viewModel: PanelViewModel

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture().onEnded {
                if NSEvent.modifierFlags.contains(.command) { viewModel.toggleMark(item) }
                else { viewModel.select(item) }
            })
            .onTapGesture(count: 2) {
                guard !NSEvent.modifierFlags.contains(.command) else { return }
                if viewModel.markedIDs.isEmpty { viewModel.activate(item) }
                else { viewModel.activateSelected(alternate: false) }
            }
            // 掴んで Finder などへ直接置けるようにする。AppKit のドラッグセッションを
            // 自分で始めるため、ここでは「動かし始めた」ことだけを拾う。
            // 二重に始まらないよう、実際の開始判定は PanelViewModel 側で行う
            .simultaneousGesture(
                DragGesture(minimumDistance: Self.dragThreshold)
                    .onChanged { _ in viewModel.beginDrag(item) }
            )
    }
}

extension View {
    func itemInteractions(_ item: ClipboardItem, viewModel: PanelViewModel) -> some View {
        modifier(ItemInteractions(item: item, viewModel: viewModel))
    }
}

/// 履歴 1 件分の表記（経過時間・大きさ）。カードと行で同じ言い方にそろえる
enum ItemDisplay {
    static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static func metaLabel(for item: ClipboardItem) -> String {
        switch item.kind {
        case .text:
            return "\(item.charCount ?? 0) 文字"
        case .link:
            return "リンク"
        case .image:
            return ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
        case .fileList:
            return "\(item.fileURLs?.count ?? 0) ファイル"
        }
    }
}
