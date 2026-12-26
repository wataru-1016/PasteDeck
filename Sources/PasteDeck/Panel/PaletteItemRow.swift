import PasteCore
import SwiftUI

/// コマンドパレットの縦リストの 1 行。
/// 下端バーのカード（`ItemCardView`）と同じ情報を 1 行に詰め、操作もカードと同じにする
struct PaletteItemRow: View {
    let item: ClipboardItem
    let isSelected: Bool
    let markOrder: Int?
    /// この行を直接貼り付けるキーの表記（先頭 9 行だけ。10 行目以降は nil）
    let quickPasteKey: String?
    @ObservedObject var viewModel: PanelViewModel

    /// 標準（100%）での行の高さ。コンパクトパレットの窓の高さの計算（`PanelLayout.paletteListHeight`）にも使う
    static let rowHeight: CGFloat = 44
    /// キー表記の列の幅。10 行目以降は表記が無くなるため、列の幅だけ残して
    /// アイコンと要約の位置がずれないようにする
    private static let keyColumnWidth: CGFloat = 32
    private static let cornerRadius: CGFloat = 8
    private static let selectionBarSize = CGSize(width: 4, height: 28)

    @StateWrapper private var isHovering = false
    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    @Environment(\.colorScheme) private var colorScheme

    /// 行はパレットの中でしか使わないが、念のため色が渡っていないときは外観に合わせて引く
    private var colors: PaletteColors { palette ?? .resolve(colorScheme) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius * scale, style: .continuous)
        return HStack(spacing: 8 * scale) {
            // コンパクトパレットはキーの列ごと出さず、行をアプリアイコンから始める
            // （⌘1〜⌘9 での貼り付けは PanelController が受けるので、表示を省いても効く）
            if viewModel.panelStyle.showsQuickPasteKeys {
                keyColumn
            }
            if let markOrder {
                Text("\(markOrder)")
                    .font(.caption2(scale: scale).weight(.bold))
                    .foregroundStyle(colors.onTintText)
                    .frame(width: 20 * scale, height: 20 * scale)
                    .background(Circle().fill(colors.accent))
            }
            Image(nsImage: AppIconProvider.icon(forBundleID: item.sourceAppBundleID))
                .resizable()
                .frame(width: 18 * scale, height: 18 * scale)
            summaryColumn
            Spacer(minLength: 4 * scale)
            trailing
        }
        .padding(.horizontal, 8 * scale)
        .frame(height: Self.rowHeight * scale)
        .background(shape.fill(backgroundColor))
        .overlay(alignment: .leading) { selectionBar }
        .overlay(
            shape.stroke(
                markOrder != nil ? colors.accent : Color.clear,
                lineWidth: 1.5
            )
        )
        // 地が透明な行でも、余白を押して選べるようにする
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .itemInteractions(item, viewModel: viewModel)
        .contextMenu { ItemContextMenu(item: item, viewModel: viewModel) }
        .itemAccessibility(item, isSelected: isSelected, markOrder: markOrder, viewModel: viewModel)
    }

    private var backgroundColor: Color {
        if isSelected { return colors.selectedRowFill }
        if isHovering { return colors.hoverRowFill }
        return .clear
    }

    // MARK: - 部品

    /// 選択中の行の左端に出す線。面の色が薄いため、選んでいる行をこの線で見分けられるようにする
    @ViewBuilder
    private var selectionBar: some View {
        if isSelected {
            Capsule()
                .fill(colors.accent)
                .frame(width: Self.selectionBarSize.width * scale, height: Self.selectionBarSize.height * scale)
                .padding(.leading, 2 * scale)
        }
    }

    private var keyColumn: some View {
        // 押せるキーを行自身に出しておく。ヒント欄に「⌘1〜9」とだけ書いても、
        // 何行目が何番なのかは数えないと分からない
        ZStack {
            if let quickPasteKey {
                KeycapView(key: quickPasteKey, fontSize: 10, isFramed: false)
                    .fixedSize()
                    .help("\(quickPasteKey) でこの項目を貼り付け")
            }
        }
        .frame(width: Self.keyColumnWidth * scale)
    }

    private var summaryColumn: some View {
        VStack(alignment: .leading, spacing: 2 * scale) {
            Text(Self.summary(for: item))
                .font(.system(size: 13 * scale))
                .foregroundStyle(item.kind == .link ? colors.linkTint : colors.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            metaLine
                .font(.caption2(scale: scale))
                .foregroundStyle(colors.secondaryText)
                .lineLimit(1)
        }
    }

    /// 補助の文字（アプリ名・経過時間・大きさ）
    @ViewBuilder
    private var metaLine: some View {
        if viewModel.panelStyle.isCompactLayout {
            // 狭い窓では、別々の Text を並べるとそれぞれが少しずつ切れて読めなくなる。
            // 1 本の文にして、末尾から省略する
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text([
                    item.sourceAppName ?? "不明なアプリ",
                    ItemDisplay.relativeFormatter.localizedString(for: item.createdAt, relativeTo: context.date),
                    ItemDisplay.metaLabel(for: item),
                ].joined(separator: " ・ "))
                .truncationMode(.tail)
            }
        } else {
            HStack(spacing: 4 * scale) {
                Text(item.sourceAppName ?? "不明なアプリ")
                Text("・")
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(ItemDisplay.relativeFormatter.localizedString(for: item.createdAt, relativeTo: context.date))
                }
                Text("・")
                Text(ItemDisplay.metaLabel(for: item))
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        // コンパクトパレットは操作ボタンを出さない。ホバー中も右端はピンと種別の印のまま
        if isHovering && viewModel.panelStyle.showsHoverActions {
            ItemHoverActions(item: item, viewModel: viewModel)
        } else {
            HStack(spacing: 6 * scale) {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10 * scale))
                        .foregroundStyle(colors.accent)
                }
                kindMark
            }
        }
    }

    /// 右端の種別の印。画像の行は、種別アイコンの代わりに小さなサムネイルを出す
    @ViewBuilder
    private var kindMark: some View {
        if item.kind == .image {
            PaletteRowThumbnail(
                item: item,
                flavorReader: viewModel.store.flavorReader,
                strokeColor: colors.controlStroke
            ) {
                kindIcon
            }
        } else {
            kindIcon
        }
    }

    private var kindIcon: some View {
        Image(systemName: item.kind.symbolName)
            .font(.system(size: 11 * scale, weight: .semibold))
            .foregroundStyle(colors.tint(for: item.kind))
    }

    /// 1 行に収める要約。改行や連続した空白を詰め、行頭から内容が読めるようにする。
    /// 画像とファイルの preview は元から 1 行の説明（「画像 幅 × 高さ」・ファイル名）になっている
    static func summary(for item: ClipboardItem) -> String {
        guard item.kind == .text || item.kind == .link else { return item.preview }
        let collapsed = item.preview
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        return collapsed.isEmpty ? "（空白のみ）" : collapsed
    }
}

/// 画像の行の右端に出す小さなサムネイル。
///
/// 読み込みは下端バーのカードと同じ `ThumbnailProvider` を通す（flavor を別スレッドで読み、
/// 縮小したものをキャッシュする）。暗号化された履歴も `FlavorReader` が復号して渡すため、
/// 行の描画では重い処理をしない。読み込み中と読み込めなかったときは種別アイコンを出す
private struct PaletteRowThumbnail<Placeholder: View>: View {
    /// 行の上下に空ける余白。サムネイルは行の高さからこの分だけを引いた高さまで使う
    private static var verticalInset: CGFloat { 2 }
    /// 行の高さ（44pt）ぎりぎりまで使う大きさ。縦横比は保ったまま、この枠の内側に収める。
    /// 幅は、横長の画像でも要約の文字を押しつぶさない範囲に抑える
    private static var maxSize: CGSize {
        CGSize(width: 64, height: PaletteItemRow.rowHeight - verticalInset * 2)
    }
    private static var cornerRadius: CGFloat { 4 }
    private static var strokeWidth: CGFloat { 1 }

    let item: ClipboardItem
    let flavorReader: FlavorReader
    let strokeColor: Color
    @ViewBuilder let placeholder: () -> Placeholder

    @StateWrapper private var thumbnail: NSImage?
    /// 読み込んだ画像がどの内容のものか。⌘E で描き込んだあとに古い画像を出さないよう、
    /// いまの内容と一致するときだけ表示する
    @StateWrapper private var loadedKey: String?
    @Environment(\.paletteScale) private var scale

    private var contentKey: String { item.id.uuidString + item.contentHash }

    var body: some View {
        Group {
            if let thumbnail, loadedKey == contentKey, let size = Self.fittedSize(for: thumbnail.size, scale: scale) {
                let shape = RoundedRectangle(cornerRadius: Self.cornerRadius * scale, style: .continuous)
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: size.width, height: size.height)
                    .clipShape(shape)
                    .overlay(shape.stroke(strokeColor, lineWidth: Self.strokeWidth))
            } else {
                placeholder()
            }
        }
        .onAppear { loadThumbnail() }
        // ⌘E で描き込んだあとも同じ行が使い回されて onAppear が再発火しないため、
        // 内容の変化（ハッシュ）を見て読み直す
        .onChange(of: item.contentHash) { loadThumbnail() }
    }

    private func loadThumbnail() {
        let expectedKey = contentKey
        // キャッシュにあればその場で、無ければ別スレッドで読んだあとメインスレッドで呼ばれる
        ThumbnailProvider.shared.thumbnail(for: item, flavorReader: flavorReader) { image in
            guard contentKey == expectedKey else { return }
            thumbnail = image
            loadedKey = image == nil ? nil : expectedKey
        }
    }

    /// 縦横比を保ったまま、`maxSize` にパレットの倍率を掛けた枠へ収めた大きさ。大きさが取れない画像は nil
    private static func fittedSize(for imageSize: CGSize, scale paletteScale: CGFloat) -> CGSize? {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let scale = min(maxSize.width / imageSize.width, maxSize.height / imageSize.height) * paletteScale
        // 極端に細長い画像でも辺が 0 に丸まって消えないよう、1pt は残す
        return CGSize(
            width: max((imageSize.width * scale).rounded(), 1),
            height: max((imageSize.height * scale).rounded(), 1)
        )
    }
}
