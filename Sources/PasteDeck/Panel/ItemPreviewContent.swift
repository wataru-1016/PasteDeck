import AppKit
import PasteCore
import SwiftUI

/// プレビュー本文の読み込み。クイックプレビューとコマンドパレットの右ペインで共有する。
///
/// 全文や高精細な画像は履歴の一覧が持っていないため、flavor から別スレッドで読み直す。
/// 選び直しが速いと古い読み込みが後から届くため、最後に頼んだものだけを反映する
final class ItemPreviewLoader: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var loadedText: String?
    @Published private(set) var isTextTruncated = false
    @Published private(set) var hasDecoration = false
    @Published private(set) var loadedImage: NSImage?
    @Published private(set) var fileExistence: [String: Bool] = [:]

    private let maxImagePixelSize: Int
    private var loadToken = UUID()

    init(maxImagePixelSize: Int = 2048) {
        self.maxImagePixelSize = maxImagePixelSize
    }

    func load(_ item: ClipboardItem, flavorReader: FlavorReader) {
        reset()
        let token = loadToken

        switch item.kind {
        case .text, .link:
            loadText(item, flavorReader: flavorReader, token: token)
        case .image:
            loadImage(item, flavorReader: flavorReader, token: token)
        case .fileList:
            loadFileExistence(item, token: token)
        }
    }

    /// 前の項目の内容を消し、読み込み中の扱いにする。まだ届いていない読み込みの結果も
    /// 捨てさせる。読み込みを遅らせて始めるとき、待つ間に前の項目の本文が残らないようにする
    func reset() {
        loadToken = UUID()
        isLoading = true
        loadedText = nil
        isTextTruncated = false
        hasDecoration = false
        loadedImage = nil
        fileExistence = [:]
    }

    private func loadText(_ item: ClipboardItem, flavorReader: FlavorReader, token: UUID) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let flavors = flavorReader.loadFlavors(id: item.id) ?? [:]
            let rawText = flavors[CaptureRules.plainTextType]
                .flatMap { String(data: $0, encoding: .utf8) }
                ?? item.preview
            let display = PreviewRules.displayText(rawText)
            let decorated = TextEditRules.discardsDecoration(flavors)
            DispatchQueue.main.async {
                guard let self, self.loadToken == token else { return }
                self.loadedText = display.text
                self.isTextTruncated = display.isTruncated
                self.hasDecoration = decorated
                self.isLoading = false
            }
        }
    }

    private func loadImage(_ item: ClipboardItem, flavorReader: FlavorReader, token: UUID) {
        let maxPixelSize = maxImagePixelSize
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let flavors = flavorReader.loadFlavors(id: item.id)
            let data = flavors?[CaptureRules.pngType] ?? flavors?["public.tiff"]
            let image = data.flatMap {
                ImageDownsampler.image(from: $0, maxPixelSize: maxPixelSize)
            }
            DispatchQueue.main.async {
                guard let self, self.loadToken == token else { return }
                self.loadedImage = image
                self.isLoading = false
            }
        }
    }

    private func loadFileExistence(_ item: ClipboardItem, token: UUID) {
        let targets = ItemPreviewBody.fileURLs(of: item)
        // 外付けやネットワークのボリュームでは確認だけでも待たされることがあるため、
        // メインスレッドの外で確かめる
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let existingSet = Set(FileLinkRules.existing(targets).map(\.absoluteString))
            var map: [String: Bool] = [:]
            for url in targets {
                map[url.absoluteString] = existingSet.contains(url.absoluteString)
            }
            DispatchQueue.main.async {
                guard let self, self.loadToken == token else { return }
                self.fileExistence = map
                self.isLoading = false
            }
        }
    }
}

/// プレビューの本文（テキスト全文・画像・リンク・ファイル一覧と存在確認）。
struct ItemPreviewBody: View {
    enum Layout {
        /// クイックプレビュー（パネル全体に重ねる）。本文の文字を選んでコピーできる
        case full
        /// コマンドパレットの右ペイン。狭い幅に合わせて並べ、文字は選べないようにする。
        /// 選べると検索欄からフォーカスが外れ、⌘C が項目のコピーではなく
        /// 選んだ文字のコピーと食い違うため（文字を選ぶのは Space の拡大プレビューで行う）
        case pane
    }

    let item: ClipboardItem
    @ObservedObject var loader: ItemPreviewLoader
    let layout: Layout
    @Environment(\.paletteColors) private var palette

    /// 本文を囲むカードの面と枠。パレットの右ペインでは地に合わせた色にする
    private var cardFill: Color { palette?.cardFill ?? Color.primary.opacity(0.04) }
    private var cardStroke: Color { palette?.cardStroke ?? Color.primary.opacity(0.08) }
    private var secondaryStyle: AnyShapeStyle { paletteStyle(palette?.secondaryText, else: .secondary) }
    private var linkTint: Color { palette?.linkTint ?? ItemKind.link.tint }
    private var warningTint: Color { palette?.imageTint ?? .orange }

    static func fileURLs(of item: ClipboardItem) -> [URL] {
        (item.fileURLs ?? []).compactMap { URL(string: $0) }
    }

    private var isSelectable: Bool { layout == .full }

    var body: some View {
        switch item.kind {
        case .text:
            textBody
        case .link:
            linkBody
        case .image:
            imageBody
        case .fileList:
            fileListBody
        }
    }

    // MARK: - テキスト

    private var textBody: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            // 右ペインは ↑ ↓ で選び直すたびに読み直すため、読み込み中の表示に切り替えると
            // ちらつく。全文が届くまでは一覧が持っている先頭部分（preview）を出しておく
            if layout == .full && loader.isLoading && loader.loadedText == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(loader.loadedText ?? item.preview)
                        .font(.system(size: 13))
                        .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary))
                        .selectableText(isSelectable)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(14)
                }
                .background(shape.fill(cardFill))
                .overlay(shape.stroke(cardStroke, lineWidth: 1))
            }

            if loader.isTextTruncated {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    Text(truncationMessage)
                }
                .font(.caption)
                .foregroundStyle(secondaryStyle)
                .lineLimit(2)
            }
        }
    }

    private var truncationMessage: String {
        "先頭 \(PreviewRules.maxTextLength.formatted()) 文字を表示しています（全 \((item.charCount ?? 0).formatted()) 文字）"
    }

    // MARK: - リンク

    private var linkBody: some View {
        let urlString = (loader.loadedText ?? item.preview).trimmingCharacters(in: .whitespacesAndNewlines)
        let targetURL = URL(string: urlString)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(linkTint)
                if let host = targetURL?.host {
                    Text(host)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(layout == .full ? nil : 1)
                        .selectableText(isSelectable)
                }
                Spacer()
                if let targetURL {
                    Button {
                        NSWorkspace.shared.open(targetURL)
                    } label: {
                        Label("ブラウザで開く", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)
                }
            }

            ScrollView {
                Text(urlString)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(linkTint)
                    .selectableText(isSelectable)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(14)
            }
            .background(shape.fill(cardFill))
            .overlay(shape.stroke(cardStroke, lineWidth: 1))
        }
    }

    // MARK: - 画像

    private var imageBody: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                shape.fill(cardFill)
                if let loadedImage = loader.loadedImage {
                    Image(nsImage: loadedImage)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                } else if loader.isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 32))
                        .foregroundStyle(paletteStyle(palette?.secondaryText, else: .quaternary))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay(shape.stroke(cardStroke, lineWidth: 1))

            if let ocrText = item.ocrText, !ocrText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("画像内の文字（検索対象）", systemImage: "text.viewfinder")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(secondaryStyle)
                    ScrollView {
                        Text(ocrText)
                            .font(.system(size: 12))
                            .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary))
                            .selectableText(isSelectable)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(10)
                    }
                    .frame(maxHeight: layout == .full ? 110 : 80)
                    .background(shape.fill(cardFill))
                    .overlay(shape.stroke(cardStroke, lineWidth: 1))
                }
            } else if item.ocrText == nil {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("文字を読み取り中…")
                        .font(.caption)
                        .foregroundStyle(paletteStyle(palette?.secondaryText, else: .tertiary))
                }
            }
        }
    }

    // MARK: - ファイル

    @ViewBuilder
    private var fileListBody: some View {
        switch layout {
        case .full:
            HStack(spacing: 16) {
                fileThumbnail
                    .frame(width: 240)
                    .frame(maxHeight: .infinity)
                fileRows
            }
        case .pane:
            // 右ペインは横幅が足りないため、サムネイルを上に置いて縦に並べる
            VStack(spacing: 12) {
                fileThumbnail
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                fileRows
            }
        }
    }

    @ViewBuilder
    private var fileThumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        if let firstURL = Self.fileURLs(of: item).first {
            PreviewFileThumbnailView(
                url: firstURL,
                cacheKey: item.id.uuidString + firstURL.absoluteString
            )
            .clipShape(shape)
            .overlay(shape.stroke(cardStroke, lineWidth: 1))
        }
    }

    private var fileRows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Self.fileURLs(of: item).enumerated()), id: \.offset) { _, url in
                    fileRow(url)
                }
            }
            .padding(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fileRow(_ url: URL) -> some View {
        let exists = loader.fileExistence[url.absoluteString]
        return HStack(alignment: .top, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary))
                        .lineLimit(layout == .full ? nil : 1)
                        .selectableText(isSelectable)
                    if exists == false {
                        Text("見つかりません")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(warningTint.opacity(0.16)))
                            .foregroundStyle(warningTint)
                            .fixedSize()
                    }
                }
                Text(url.deletingLastPathComponent().path)
                    .font(.caption2)
                    .foregroundStyle(secondaryStyle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .selectableText(isSelectable)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(cardFill)
        )
    }
}

/// 種別の小さな札（テキスト / リンク / 画像 / ファイル）
struct ItemKindBadge: View {
    let kind: ItemKind
    @Environment(\.paletteColors) private var palette

    var body: some View {
        let tint = palette?.tint(for: kind) ?? kind.tint
        return Label(kind.label, systemImage: kind.symbolName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(palette?.kindBadgeFillOpacity ?? 0.14)))
            .foregroundStyle(tint)
            .fixedSize()
    }
}

/// 「書式付き」の札。保存すると書式が消える項目かどうかを先に知らせる
struct DecorationBadge: View {
    @Environment(\.paletteColors) private var palette

    var body: some View {
        Text("書式付き")
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(palette?.controlFill ?? Color.primary.opacity(0.08)))
            .foregroundStyle(paletteStyle(palette?.secondaryText, else: .secondary))
            .fixedSize()
    }
}

/// プレビューの見出しに出す日時と大きさ
enum ItemPreviewMeta {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func summary(for item: ClipboardItem) -> String {
        let timestamp = dateFormatter.string(from: item.createdAt)
        switch item.kind {
        case .text:
            return "\(timestamp)  ・  \(item.charCount ?? 0) 文字"
        case .link:
            return "\(timestamp)  ・  リンク"
        case .image:
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
            return "\(timestamp)  ・  \(item.preview)  ・  \(sizeText)"
        case .fileList:
            return "\(timestamp)  ・  \(item.fileURLs?.count ?? 0) ファイル"
        }
    }

    /// ⌘E で開ける項目か。編集ボタンとヒントの出し分けに使う
    static func canEdit(_ item: ClipboardItem) -> Bool {
        switch item.kind {
        case .text, .link:
            return TextEditRules.canEdit(kind: item.kind, byteSize: item.byteSize)
        case .image:
            return ImageEditRules.canEdit(kind: item.kind, byteSize: item.byteSize)
        case .fileList:
            return false
        }
    }
}

private extension View {
    /// 文字を選べるかどうかを切り替える。`.textSelection` は有効と無効で型が違い、
    /// 三項演算子では書き分けられないため分岐をここにまとめる
    @ViewBuilder
    func selectableText(_ isSelectable: Bool) -> some View {
        if isSelectable {
            textSelection(.enabled)
        } else {
            textSelection(.disabled)
        }
    }
}

/// プレビュー用の大きめ Quick Look サムネイル表示
private struct PreviewFileThumbnailView: View {
    let url: URL
    let cacheKey: String

    @StateWrapper private var thumbnail: NSImage?
    @StateWrapper private var loadedKey: String?

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.04))
            .overlay {
                if let thumbnail, loadedKey == cacheKey {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .scaledToFit()
                        .frame(width: 64, height: 64)
                }
            }
            .onAppear { loadThumbnail() }
            .onChange(of: cacheKey) {
                thumbnail = nil
                loadedKey = nil
                loadThumbnail()
            }
    }

    private func loadThumbnail() {
        let expectedKey = cacheKey
        FileThumbnailProvider.shared.thumbnail(for: url, cacheKey: expectedKey) { image in
            guard cacheKey == expectedKey else { return }
            thumbnail = image
            loadedKey = expectedKey
        }
    }
}
