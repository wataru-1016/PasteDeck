import PasteCore
import SwiftUI

/// コマンドパレットの右ペイン。選んでいる項目の概要を常に出しておく。
///
/// 本文はクイックプレビューと同じく全文（上限は `PreviewRules.maxTextLength`）を出す。
/// 画像は右ペインの大きさに合わせて小さめに縮める。文字の選択は
/// Space / ⌘Y の拡大プレビュー（`QuickPreviewOverlay`）で行う
struct PalettePreviewPane: View {
    private static let maxImagePixelSize = 1200
    /// 選び直してから読み込みを始めるまでの待ち時間。↑ ↓ を押し続けている間は
    /// 読み込みを始めず、止まった項目だけを読む
    private static let loadDelay: Duration = .milliseconds(100)

    /// 読み直すきっかけ。項目が替わったとき、内容が書き換わったとき（⌘E の保存）、
    /// パネルを開き直したとき（ファイルの有無が変わっているかもしれない）、
    /// 拡大プレビューを閉じたとき
    private struct LoadKey: Equatable {
        let id: UUID
        let contentHash: String
        let showToken: Int
        let isPreviewing: Bool
    }

    let item: ClipboardItem
    @ObservedObject var viewModel: PanelViewModel

    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    @StateObject private var loader = ItemPreviewLoader(
        maxImagePixelSize: PalettePreviewPane.maxImagePixelSize
    )

    private var loadKey: LoadKey {
        LoadKey(
            id: item.id,
            contentHash: item.contentHash,
            showToken: viewModel.showToken,
            isPreviewing: viewModel.isPreviewing
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            header
            ItemPreviewBody(item: item, loader: loader, layout: .pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14 * scale)
        // id が替わると前の待ちは取り消される。表示されたときにも 1 回走る
        .task(id: loadKey) {
            // 待つ間に前の項目の本文が残らないよう、先に空にする
            loader.reset()
            // 拡大プレビューの間は同じ項目を全面で読み込んでいるため、裏では読まない
            guard !viewModel.isPreviewing else { return }
            try? await Task.sleep(for: Self.loadDelay)
            guard !Task.isCancelled else { return }
            loadContent()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8 * scale) {
            Image(nsImage: AppIconProvider.icon(forBundleID: item.sourceAppBundleID))
                .resizable()
                .frame(width: 20 * scale, height: 20 * scale)

            VStack(alignment: .leading, spacing: 2 * scale) {
                HStack(spacing: 6 * scale) {
                    Text(item.sourceAppName ?? "不明なアプリ")
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .lineLimit(1)
                    ItemKindBadge(kind: item.kind)
                    if item.kind == .text, loader.hasDecoration {
                        DecorationBadge()
                    }
                }
                Text(ItemPreviewMeta.summary(for: item))
                    .font(.caption(scale: scale))
                    .foregroundStyle(paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
                    .lineLimit(1)
            }

            Spacer(minLength: 8 * scale)

            Button {
                viewModel.beginPreview(item)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11 * scale, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .scaledControl(.small, scale: scale)
            .help("拡大プレビュー（Space / ⌘Y）")
            .accessibilityLabel("拡大プレビュー")
        }
    }

    private func loadContent() {
        loader.load(item, flavorReader: viewModel.store.flavorReader)
    }
}
