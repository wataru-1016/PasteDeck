import AppKit
import PasteCore
import SwiftUI

/// Space / ⌘Y のクイックプレビュー画面。
///
/// `TextEditorOverlay` / `ImageEditorOverlay` と同じビジュアル言語でパネル内に重ねる。
/// キー操作は `PanelController.handlePreviewKey(_:modifiers:)` が担当する。
struct QuickPreviewOverlay: View {
    private static let maxImagePixelSize = 2048

    let item: ClipboardItem
    @ObservedObject var viewModel: PanelViewModel

    @State private var loadToken = UUID()
    @State private var isLoading = false
    @State private var loadedText: String?
    @State private var isTextTruncated = false
    @State private var hasDecoration = false
    @State private var loadedImage: NSImage?
    @State private var fileExistence: [String: Bool] = [:]

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var canEdit: Bool {
        switch item.kind {
        case .text, .link:
            return TextEditRules.canEdit(kind: item.kind, byteSize: item.byteSize)
        case .image:
            return ImageEditRules.canEdit(kind: item.kind, byteSize: item.byteSize)
        case .fileList:
            return false
        }
    }

    private var fileURLs: [URL] {
        (item.fileURLs ?? []).compactMap { URL(string: $0) }
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.5))
                .contentShape(Rectangle())
                .onTapGesture { viewModel.endPreview() }

            previewCard
        }
        .onAppear { loadContent() }
        .onChange(of: item.id) { loadContent() }
        .onChange(of: item.contentHash) { loadContent() }
    }

    private var previewCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            header
            Divider().opacity(0.5)
            bodyContent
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

                    kindBadge

                    if item.kind == .text, hasDecoration {
                        Text("書式付き")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(metaSummary)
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
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(index <= 0)
                    .help("前の項目（←）")

                    Text("\(index + 1) / \(viewModel.visible.count)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 48)

                    Button {
                        viewModel.moveSelection(1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(index >= viewModel.visible.count - 1)
                    .help("次の項目（→）")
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

    private var kindBadge: some View {
        Label(item.kind.label, systemImage: item.kind.symbolName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(item.kind.tint.opacity(0.14)))
            .foregroundStyle(item.kind.tint)
    }

    private var metaSummary: String {
        let timestamp = Self.dateFormatter.string(from: item.createdAt)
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

    // MARK: - 本文

    @ViewBuilder
    private var bodyContent: some View {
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

    private var textBody: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            if isLoading && loadedText == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(loadedText ?? item.preview)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(14)
                }
                .background(shape.fill(Color.primary.opacity(0.04)))
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }

            if isTextTruncated {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                    Text("先頭 \(PreviewRules.maxTextLength.formatted()) 文字を表示しています（全 \((item.charCount ?? 0).formatted()) 文字）")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var linkBody: some View {
        let urlString = (loadedText ?? item.preview).trimmingCharacters(in: .whitespacesAndNewlines)
        let targetURL = URL(string: urlString)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(ItemKind.link.tint)
                if let host = targetURL?.host {
                    Text(host)
                        .font(.system(size: 16, weight: .semibold))
                        .textSelection(.enabled)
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
                    .foregroundStyle(ItemKind.link.tint)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(14)
            }
            .background(shape.fill(Color.primary.opacity(0.04)))
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }

    private var imageBody: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                shape.fill(Color.primary.opacity(0.04))
                if let loadedImage {
                    Image(nsImage: loadedImage)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                } else if isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 32))
                        .foregroundStyle(.quaternary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))

            if let ocrText = item.ocrText, !ocrText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("画像内の文字（検索対象）", systemImage: "text.viewfinder")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(ocrText)
                            .font(.system(size: 12))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(10)
                    }
                    .frame(maxHeight: 110)
                    .background(shape.fill(Color.primary.opacity(0.04)))
                    .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))
                }
            } else if item.ocrText == nil {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("文字を読み取り中…")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var fileListBody: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 16) {
            if let firstURL = fileURLs.first {
                PreviewFileThumbnailView(
                    url: firstURL,
                    cacheKey: item.id.uuidString + firstURL.absoluteString
                )
                .frame(width: 240)
                .frame(maxHeight: .infinity)
                .clipShape(shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(fileURLs.enumerated()), id: \.offset) { _, url in
                        let exists = fileExistence[url.absoluteString]
                        HStack(alignment: .top, spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 28, height: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(url.lastPathComponent)
                                        .font(.system(size: 13, weight: .medium))
                                        .textSelection(.enabled)
                                    if exists == false {
                                        Text("見つかりません")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(url.deletingLastPathComponent().path)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
                .padding(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var footerHints: String {
        let alternateLabel = viewModel.alternatePaste == .plainText ? "プレーン" : "ファイル"
        var parts = ["←→ 切替", "↩ 貼り付け", "⌥↩ コピー", "⇧↩ \(alternateLabel)"]
        if canEdit {
            parts.append("⌘E 編集")
        }
        parts.append("Space / esc 閉じる")
        return parts.joined(separator: "　")
    }

    // MARK: - 非同期読み込み

    private func loadContent() {
        let token = UUID()
        loadToken = token
        isLoading = true
        loadedText = nil
        isTextTruncated = false
        hasDecoration = false
        loadedImage = nil
        fileExistence = [:]

        let targetItem = item
        let flavorReader = viewModel.store.flavorReader

        switch targetItem.kind {
        case .text, .link:
            DispatchQueue.global(qos: .userInitiated).async {
                let flavors = flavorReader.loadFlavors(id: targetItem.id) ?? [:]
                let rawText = flavors[CaptureRules.plainTextType]
                    .flatMap { String(data: $0, encoding: .utf8) }
                    ?? targetItem.preview
                let display = PreviewRules.displayText(rawText)
                let decorated = TextEditRules.discardsDecoration(flavors)
                DispatchQueue.main.async {
                    guard loadToken == token else { return }
                    loadedText = display.text
                    isTextTruncated = display.isTruncated
                    hasDecoration = decorated
                    isLoading = false
                }
            }

        case .image:
            DispatchQueue.global(qos: .userInitiated).async {
                let flavors = flavorReader.loadFlavors(id: targetItem.id)
                let data = flavors?[CaptureRules.pngType] ?? flavors?["public.tiff"]
                let image = data.flatMap {
                    ImageDownsampler.image(from: $0, maxPixelSize: Self.maxImagePixelSize)
                }
                DispatchQueue.main.async {
                    guard loadToken == token else { return }
                    loadedImage = image
                    isLoading = false
                }
            }

        case .fileList:
            let targets = fileURLs
            DispatchQueue.global(qos: .utility).async {
                let existingSet = Set(FileLinkRules.existing(targets).map(\.absoluteString))
                var map: [String: Bool] = [:]
                for url in targets {
                    map[url.absoluteString] = existingSet.contains(url.absoluteString)
                }
                DispatchQueue.main.async {
                    guard loadToken == token else { return }
                    fileExistence = map
                    isLoading = false
                }
            }
        }
    }
}

/// プレビュー用の大きめ Quick Look サムネイル表示
private struct PreviewFileThumbnailView: View {
    let url: URL
    let cacheKey: String

    @State private var thumbnail: NSImage?
    @State private var loadedKey: String?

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
