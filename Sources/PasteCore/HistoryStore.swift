import Combine
import Foundation

/// クリップボード履歴の中核。取り込み・重複排除・ピン留め・上限管理・永続化を担う。
/// UI からは ObservableObject として購読する。メインスレッドからの利用を前提とする。
public final class HistoryStore: ObservableObject {
    @Published public private(set) var items: [ClipboardItem] = []
    @Published public private(set) var isTemporaryMode = false

    private let persistenceBox: PersistenceBox
    /// 現在の永続化ストア（暗号化 ON/OFF 切替で差し替わる）
    public var persistence: Persistence { persistenceBox.current }
    public private(set) var policy: RetentionPolicy

    /// シークレットモード中に退避しておく通常履歴
    private var savedItems: [ClipboardItem] = []
    /// シークレットモード中だけ使うメモリ内の実データストア
    private var temporaryFlavors: MemoryFlavorStore?

    /// バックグラウンドでの flavor 読み込みに使うスレッドセーフなリーダー。
    /// シークレットモード中はメモリ内ストア、通常モードでは現在の `Persistence` を参照する
    public var flavorReader: FlavorReader {
        if isTemporaryMode, let temporaryFlavors {
            return FlavorReader { id in temporaryFlavors.load(id: id) }
        }
        let box = persistenceBox
        return FlavorReader { id in box.current.loadFlavors(id: id) }
    }

    public init(persistence: Persistence, policy: RetentionPolicy = .default) {
        self.persistenceBox = PersistenceBox(persistence)
        self.policy = policy
        // 復号不能時は既存ファイルを保護するため、退避も孤児削除も行わずに空で起動する
        guard persistence.canReadIndex() else {
            self.items = []
            return
        }
        self.items = persistence.loadIndex()
        applyRetention()
        persistence.pruneFlavors(keeping: Set(items.map(\.id)))
    }

    /// 暗号化 ON/OFF の切替後に `Persistence` を差し替える
    public func updatePersistence(_ newPersistence: Persistence) {
        persistenceBox.update(newPersistence)
    }

    // MARK: - シークレットモード

    /// 通常履歴を隠し、メモリ上だけの使い捨て履歴空間へ切り替える
    public func beginTemporaryMode() {
        guard !isTemporaryMode else { return }
        savedItems = items
        temporaryFlavors = MemoryFlavorStore()
        isTemporaryMode = true
        items = []
    }

    /// シークレット履歴をすべて破棄して通常履歴を復元する。戻り値は破棄されたアイテム ID 一覧
    @discardableResult
    public func endTemporaryMode() -> [UUID] {
        guard isTemporaryMode else { return [] }
        let discarded = items.map(\.id)
        temporaryFlavors?.removeAll()
        temporaryFlavors = nil
        isTemporaryMode = false
        items = savedItems
        savedItems = []
        applyRetention()
        return discarded
    }

    // MARK: - 保持ポリシー

    public func updatePolicy(_ newPolicy: RetentionPolicy, now: Date = Date()) {
        policy = newPolicy
        applyRetention(now: now)
    }

    /// 現在のポリシーで期限切れ・件数超過を整理する。
    /// 起動時・ポリシー変更時・定期チェックから呼ばれる
    public func applyRetention(now: Date = Date()) {
        let retained = retainedItems(from: items, now: now)
        guard retained != items else { return }
        items = retained
        persistIndex()
    }

    // MARK: - 取り込み

    public func ingest(_ content: CapturedContent, at now: Date = Date()) {
        let plainText = content.flavors[CaptureRules.plainTextType]
            .flatMap { String(data: $0, encoding: .utf8) }
        let hasImage = CaptureRules.imageTypes.contains { content.flavors[$0] != nil }

        guard let kind = CaptureRules.detectKind(
            text: plainText,
            hasImage: hasImage,
            fileURLCount: content.fileURLs.count
        ) else { return }

        let byteSize = content.flavors.values.reduce(0) { $0 + $1.count }
        guard byteSize <= CaptureRules.maxItemBytes else { return }

        let hash = CaptureRules.contentHash(flavors: content.flavors, fileURLs: content.fileURLs)

        // 既存アイテムと同一内容なら先頭へ移動（ピン状態・保存済みデータは維持）
        if let index = items.firstIndex(where: { $0.contentHash == hash }) {
            let moved = Self.recopied(items[index], from: content, at: now)
            var updated = items
            updated.remove(at: index)
            updated.insert(moved, at: 0)
            items = updated
            persistIndex()
            return
        }

        let preview = Self.preview(for: kind, text: plainText, content: content)
        let item = ClipboardItem(
            id: UUID(),
            kind: kind,
            preview: preview,
            searchText: Self.searchText(for: kind, text: plainText, hint: content.searchHint,
                                        preview: preview),
            charCount: plainText?.count,
            fileURLs: content.fileURLs.isEmpty ? nil : content.fileURLs,
            sourceAppName: content.sourceAppName,
            sourceAppBundleID: content.sourceAppBundleID,
            createdAt: now,
            isPinned: false,
            byteSize: byteSize,
            contentHash: hash
        )

        if !content.flavors.isEmpty {
            do {
                try saveFlavors(content.flavors, id: item.id)
            } catch {
                Log.error("データの保存に失敗しました: \(error)")
                return
            }
        }

        var updated = items
        updated.insert(item, at: 0)
        items = retainedItems(from: updated, now: now)
        persistIndex()
    }

    // MARK: - 操作

    public func flavors(for id: UUID) -> [String: Data]? {
        loadFlavors(id: id)
    }

    public func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var updated = items
        updated[index].isPinned.toggle()
        items = updated
        persistIndex()
    }

    /// 消したアイテムを返す。`restore(_:)` に渡すと元へ戻せる。
    /// 実データはディスクから消えているため、戻さないなら呼び出し側が捨てるだけでよい
    @discardableResult
    public func delete(_ id: UUID) -> DeletedItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let deleted = DeletedItem(
            item: items[index],
            index: index,
            flavors: loadFlavors(id: id),
            isTemporary: isTemporaryMode
        )
        deleteFlavors(id: id)
        var updated = items
        updated.remove(at: index)
        items = updated
        persistIndex()
        return deleted
    }

    /// 消したアイテムを元の位置へ戻す。戻したアイテム（同じ内容をコピーし直していたら、
    /// そのアイテム）の ID を返し、戻せなければ nil を返す
    public func restore(_ deleted: DeletedItem) -> UUID? {
        // 通常の履歴をシークレット履歴へ（またはその逆に）混ぜない
        guard deleted.isTemporary == isTemporaryMode else { return nil }

        // 消したあとに同じ内容をコピーし直していたら、二重に並べずピン留めだけ引き継ぐ
        if let index = items.firstIndex(where: { $0.contentHash == deleted.item.contentHash }) {
            if deleted.item.isPinned, !items[index].isPinned { togglePin(items[index].id) }
            return items[index].id
        }

        if let flavors = deleted.flavors {
            do {
                try saveFlavors(flavors, id: deleted.item.id)
            } catch {
                Log.error("削除した履歴を戻せませんでした: \(error)")
                return nil
            }
        }
        var updated = items
        updated.insert(deleted.item, at: min(deleted.index, updated.count))
        items = updated
        persistIndex()
        return deleted.item.id
    }

    /// 貼り付け時に呼ぶ。アイテムを先頭へ移動し、コピー時刻を更新する
    public func moveToFront(_ id: UUID, at now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var moved = items[index]
        moved.createdAt = now
        var updated = items
        updated.remove(at: index)
        updated.insert(moved, at: 0)
        items = updated
        persistIndex()
    }

    public func clearUnpinned() {
        for item in items where !item.isPinned {
            deleteFlavors(id: item.id)
        }
        items = items.filter(\.isPinned)
        persistIndex()
    }

    public var unpinnedCount: Int {
        items.lazy.filter { !$0.isPinned }.count
    }

    // MARK: - 編集

    /// アイテムのテキストを差し替える（⌘E での編集）。
    ///
    /// 装飾（RTF・HTML）や画像の flavor は破棄し、プレーンテキストだけのアイテムにする。
    /// 理由は `TextEditRules` を参照。派生値（種別・preview・文字数・バイト数・ハッシュ）は
    /// すべて引き直す。ID・ピン状態・並び順・コピー元アプリは保持する
    public func replaceText(_ text: String, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let original = items[index]
        guard TextEditRules.canEdit(kind: original.kind, byteSize: original.byteSize) else { return }

        // URL を編集して URL でなくなる（またはその逆）ことがあるため種別も引き直す
        guard let kind = CaptureRules.detectKind(
            text: text,
            hasImage: false,
            fileURLCount: 0
        ) else { return }

        let flavors = TextEditRules.flavors(forEditedText: text)
        do {
            try saveFlavors(flavors, id: id)
        } catch {
            Log.error("編集内容の保存に失敗しました: \(error)")
            return
        }

        var updated = items
        updated[index] = ClipboardItem(
            id: original.id,
            kind: kind,
            preview: CaptureRules.makePreview(text),
            searchText: CaptureRules.searchText(text),
            ocrText: nil,
            charCount: text.count,
            fileURLs: nil,
            sourceAppName: original.sourceAppName,
            sourceAppBundleID: original.sourceAppBundleID,
            createdAt: original.createdAt,
            isPinned: original.isPinned,
            byteSize: flavors.values.reduce(0) { $0 + $1.count },
            contentHash: CaptureRules.contentHash(flavors: flavors, fileURLs: [])
        )
        items = updated
        persistIndex()
    }

    /// アイテムの画像を差し替える（⌘E での編集）。
    ///
    /// `replaceText` と同じく、派生値（preview・バイト数・ハッシュ）を引き直し、
    /// ID・ピン状態・並び順・コピー元アプリ・コピー時刻は保持する。
    /// 画像以外の flavor は破棄する（理由は `ImageEditRules.flavors(forEditedPNG:)`）
    public func replaceImage(
        _ png: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        for id: UUID
    ) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let original = items[index]
        guard ImageEditRules.canEdit(kind: original.kind, byteSize: original.byteSize) else { return }
        guard ImageEditRules.canStore(byteCount: png.count) else {
            Log.error("編集後の画像が大きすぎるため保存しませんでした: \(png.count) バイト")
            return
        }

        let flavors = ImageEditRules.flavors(forEditedPNG: png)
        do {
            try saveFlavors(flavors, id: id)
        } catch {
            Log.error("編集した画像の保存に失敗しました: \(error)")
            return
        }

        let sizeLabel = ImageEditRules.sizeLabel(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        var updated = items
        updated[index] = ClipboardItem(
            id: original.id,
            kind: .image,
            preview: Self.imagePreview(sizeLabel: sizeLabel),
            // 画像に検索できる本文は無い
            searchText: nil,
            // 黒塗り・モザイクなどで隠した文字が検索に残らないよう、OCR 結果は必ず消す
            ocrText: nil,
            charCount: nil,
            fileURLs: nil,
            sourceAppName: original.sourceAppName,
            sourceAppBundleID: original.sourceAppBundleID,
            createdAt: original.createdAt,
            isPinned: original.isPinned,
            byteSize: png.count,
            contentHash: CaptureRules.contentHash(flavors: flavors, fileURLs: [])
        )
        items = updated
        persistIndex()
    }

    /// 画像からバックグラウンドで抽出した検索用テキストを保存する。
    ///
    /// 削除済みや上書き編集済みの画像へ古い解析結果が紛れ込まないよう、
    /// `contentHash` が一致するときだけ反映する。並び順・時刻・ピン状態は変えない
    public func setOCRText(_ rawText: String, for id: UUID, expectedContentHash: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let original = items[index]
        guard original.kind == .image, original.contentHash == expectedContentHash else { return }

        let normalized = CaptureRules.ocrSearchText(rawText)
        guard original.ocrText != normalized else { return }

        var updated = items
        updated[index] = ClipboardItem(
            id: original.id,
            kind: original.kind,
            preview: original.preview,
            searchText: original.searchText,
            ocrText: normalized,
            charCount: original.charCount,
            fileURLs: original.fileURLs,
            sourceAppName: original.sourceAppName,
            sourceAppBundleID: original.sourceAppBundleID,
            createdAt: original.createdAt,
            isPinned: original.isPinned,
            byteSize: original.byteSize,
            contentHash: original.contentHash
        )
        items = updated
        persistIndex()
    }

    // MARK: - 内部処理

    private func saveFlavors(_ flavors: [String: Data], id: UUID) throws {
        if isTemporaryMode, let temporaryFlavors {
            temporaryFlavors.save(flavors, id: id)
            return
        }
        try persistence.saveFlavors(flavors, id: id)
    }

    private func loadFlavors(id: UUID) -> [String: Data]? {
        if isTemporaryMode, let temporaryFlavors {
            return temporaryFlavors.load(id: id)
        }
        return persistence.loadFlavors(id: id)
    }

    private func deleteFlavors(id: UUID) {
        if isTemporaryMode, let temporaryFlavors {
            temporaryFlavors.delete(id: id)
            return
        }
        persistence.deleteFlavors(id: id)
    }

    private func persistIndex() {
        guard !isTemporaryMode else { return }
        do {
            try persistence.saveIndex(items)
        } catch {
            Log.error("履歴インデックスの保存に失敗しました: \(error)")
        }
    }

    /// 保持ポリシーを適用した結果を返す。
    /// 期限切れ → 件数超過の順に、ピン留め以外の古いアイテムから削除する
    private func retainedItems(from list: [ClipboardItem], now: Date) -> [ClipboardItem] {
        var result = list

        if let maxAge = policy.maxAge {
            let cutoff = now.addingTimeInterval(-maxAge)
            for item in result where !item.isPinned && item.createdAt < cutoff {
                deleteFlavors(id: item.id)
            }
            result = result.filter { $0.isPinned || $0.createdAt >= cutoff }
        }

        if let maxItems = policy.maxItems {
            while result.count > maxItems, let index = result.lastIndex(where: { !$0.isPinned }) {
                deleteFlavors(id: result[index].id)
                result.remove(at: index)
            }
        }

        return result
    }

    /// 画像カードの見出し。取り込み時と ⌘E の編集後で同じ文言にする
    private static func imagePreview(sizeLabel: String?) -> String {
        sizeLabel.map { "画像 \($0)" } ?? "画像"
    }

    /// 同じ内容を再コピーしたときの姿。中身は変わらないので、更新するのは
    /// 「いつ・どこからコピーしたか」だけにする。
    ///
    /// コピー元を古いまま残すと、たとえば Safari からコピー済みの文章を画面読み取りで
    /// 取り込み直しても「画面読み取り」で検索に出てこない。
    /// 名前と bundleID は必ず対で入れ替える（片方だけ残すとアイコンと名前がちぐはぐになる）
    private static func recopied(
        _ existing: ClipboardItem,
        from content: CapturedContent,
        at now: Date
    ) -> ClipboardItem {
        let hasNewSource = content.sourceAppName != nil || content.sourceAppBundleID != nil
        return ClipboardItem(
            id: existing.id,
            kind: existing.kind,
            preview: existing.preview,
            searchText: existing.kind == .image && content.searchHint != nil
                ? Self.searchText(for: .image, text: nil, hint: content.searchHint, preview: existing.preview)
                : existing.searchText,
            ocrText: existing.ocrText,
            charCount: existing.charCount,
            fileURLs: existing.fileURLs,
            sourceAppName: hasNewSource ? content.sourceAppName : existing.sourceAppName,
            sourceAppBundleID: hasNewSource ? content.sourceAppBundleID : existing.sourceAppBundleID,
            createdAt: now,
            isPinned: existing.isPinned,
            byteSize: existing.byteSize,
            contentHash: existing.contentHash
        )
    }

    /// 画像はファイル名を追加するときもプレビューを検索対象に残す。
    private static func searchText(for kind: ItemKind, text: String?, hint: String?, preview: String) -> String? {
        switch kind {
        case .text, .link:
            return CaptureRules.searchText(text ?? "")
        case .image:
            return hint.map { preview + "\n" + String($0.prefix(CaptureRules.searchTextMaxLength)) }
        case .fileList:
            return nil
        }
    }

    private static func preview(for kind: ItemKind, text: String?, content: CapturedContent) -> String {
        switch kind {
        case .text, .link:
            return CaptureRules.makePreview(text ?? "")
        case .image:
            return imagePreview(sizeLabel: content.imageSizeLabel)
        case .fileList:
            return content.fileURLs
                .compactMap { URL(string: $0)?.lastPathComponent }
                .joined(separator: ", ")
        }
    }
}
