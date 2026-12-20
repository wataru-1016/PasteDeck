import Foundation

/// 履歴の永続化。
/// - `items.json` … メタデータのインデックス
/// - `flavors/<UUID>.plist` … 各アイテムの生データ（UTI → Data の辞書）
///
/// `cipher` を渡すと保存時に AES-256-GCM で暗号化し、読み込み時はマジックヘッダで
/// 平文と暗号文を自動判別する。復号できない場合は退避・孤児削除を一切行わない
public struct Persistence: Sendable {
    public enum IndexLoadError: Error, Equatable {
        case decryptionFailed
        case corrupted
    }

    public let rootURL: URL
    public let cipher: HistoryCipher?
    private let indexURL: URL
    private let flavorsDir: URL

    public var isEncrypted: Bool { cipher != nil }

    public init(rootURL: URL, cipher: HistoryCipher? = nil) throws {
        self.rootURL = rootURL
        self.cipher = cipher
        self.indexURL = rootURL.appendingPathComponent("items.json")
        self.flavorsDir = rootURL.appendingPathComponent("flavors", isDirectory: true)
        // クリップボード内容を含むため、所有者のみアクセス可能にする
        try FileManager.default.createDirectory(
            at: flavorsDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    public static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = base.appendingPathComponent("PasteDeck", isDirectory: true)

        // 旧アプリ名（PasteLocal）時代の履歴があれば一度だけ引き継ぐ
        let legacyRoot = base.appendingPathComponent("PasteLocal", isDirectory: true)
        if !FileManager.default.fileExists(atPath: root.path),
           FileManager.default.fileExists(atPath: legacyRoot.path) {
            do {
                try FileManager.default.moveItem(at: legacyRoot, to: root)
            } catch {
                Log.error("旧履歴ディレクトリの移行に失敗しました: \(error)")
            }
        }
        return root
    }

    /// 指定ディレクトリ配下に暗号化済みの `items.json` または `flavors/*.plist` が存在するか判定する
    public static func hasEncryptedData(at rootURL: URL) -> Bool {
        let indexURL = rootURL.appendingPathComponent("items.json")
        if hasMagicHeader(at: indexURL) { return true }

        let flavorsDir = rootURL.appendingPathComponent("flavors", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: flavorsDir.path)) ?? []
        for file in files where file.hasSuffix(".plist") {
            if hasMagicHeader(at: flavorsDir.appendingPathComponent(file)) {
                return true
            }
        }
        return false
    }

    private struct IndexFile: Codable {
        var version: Int
        var items: [ClipboardItem]
    }

    /// インデックスを読み込む。復号不能とデータ破損をエラー種別で区別する
    public func loadIndexThrowing() throws -> [ClipboardItem] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        let raw: Data
        do {
            raw = try Data(contentsOf: indexURL)
        } catch {
            throw IndexLoadError.corrupted
        }

        let payload: Data
        if HistoryCipher.isEncrypted(raw) {
            guard let cipher else {
                throw IndexLoadError.decryptionFailed
            }
            do {
                payload = try cipher.decrypt(raw)
            } catch {
                throw IndexLoadError.decryptionFailed
            }
        } else {
            payload = raw
        }

        do {
            return try JSONDecoder().decode(IndexFile.self, from: payload).items
        } catch {
            throw IndexLoadError.corrupted
        }
    }

    /// インデックスが復号不能でなく読めるか確認する（破損 JSON は退避対象なので true）
    public func canReadIndex() -> Bool {
        do {
            _ = try loadIndexThrowing()
            return true
        } catch IndexLoadError.decryptionFailed {
            return false
        } catch {
            return true
        }
    }

    public func loadIndex() -> [ClipboardItem] {
        do {
            return try loadIndexThrowing()
        } catch IndexLoadError.decryptionFailed {
            Log.error("履歴インデックスを復号できないため、既存ファイルを保護して読み込みを中断しました")
            return []
        } catch {
            Log.error("履歴インデックスの読み込みに失敗しました: \(error)")
            let backupURL = rootURL.appendingPathComponent("items.corrupt.json")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.moveItem(at: indexURL, to: backupURL)
            return []
        }
    }

    public func saveIndex(_ items: [ClipboardItem]) throws {
        let encoder = JSONEncoder()
        // Date は内部表現 (timeIntervalSinceReferenceDate) のまま保存する。
        // secondsSince1970 等へ変換すると浮動小数点誤差で復元時に値がズレる
        encoder.outputFormatting = [.sortedKeys]
        let raw = try encoder.encode(IndexFile(version: 1, items: items))
        let data = try cipher?.encrypt(raw) ?? raw
        try writeRestricted(data, to: indexURL)
    }

    public func saveFlavors(_ flavors: [String: Data], id: UUID) throws {
        let raw = try PropertyListSerialization.data(
            fromPropertyList: flavors,
            format: .binary,
            options: 0
        )
        let data = try cipher?.encrypt(raw) ?? raw
        try writeRestricted(data, to: flavorURL(id))
    }

    public func loadFlavors(id: UUID) -> [String: Data]? {
        guard let raw = try? Data(contentsOf: flavorURL(id)) else { return nil }
        let payload: Data
        if HistoryCipher.isEncrypted(raw) {
            guard let cipher, let decrypted = try? cipher.decrypt(raw) else { return nil }
            payload = decrypted
        } else {
            payload = raw
        }
        let plist = try? PropertyListSerialization.propertyList(from: payload, options: [], format: nil)
        return plist as? [String: Data]
    }

    public func deleteFlavors(id: UUID) {
        try? FileManager.default.removeItem(at: flavorURL(id))
    }

    /// インデックスに存在しない孤児データファイルを削除する（クラッシュ時の整合性回復）。
    /// 復号できないときは孤児と誤認して全削除されないよう何もしない
    public func pruneFlavors(keeping ids: Set<UUID>) {
        guard canReadIndex() else { return }
        let keepNames = Set(ids.map { $0.uuidString + ".plist" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: flavorsDir.path)) ?? []
        for file in files where !keepNames.contains(file) {
            try? FileManager.default.removeItem(at: flavorsDir.appendingPathComponent(file))
        }
    }

    /// `items.json` と `flavors/*.plist` 全件を平文⇄暗号文へ一括変換する（冪等）。
    /// - `targetCipher != nil`: 平文を暗号化。既に暗号化済みなら同一鍵で復号確認してスキップする
    /// - `targetCipher == nil`: 暗号文を平文へ復号。既に平文ならスキップする
    public func migrateAllFiles(to targetCipher: HistoryCipher?) throws {
        var targets: [URL] = []
        if FileManager.default.fileExists(atPath: indexURL.path) {
            targets.append(indexURL)
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: flavorsDir.path)) ?? []
        for file in files where file.hasSuffix(".plist") {
            targets.append(flavorsDir.appendingPathComponent(file))
        }

        for url in targets {
            let raw = try Data(contentsOf: url)
            if let targetCipher {
                if HistoryCipher.isEncrypted(raw) {
                    _ = try targetCipher.decrypt(raw)
                    continue
                }
                let encrypted = try targetCipher.encrypt(raw)
                try writeRestricted(encrypted, to: url)
            } else {
                guard HistoryCipher.isEncrypted(raw) else { continue }
                guard let currentCipher = cipher else {
                    throw HistoryCipher.CipherError.decryptionFailed
                }
                let plaintext = try currentCipher.decrypt(raw)
                try writeRestricted(plaintext, to: url)
            }
        }
    }

    private func writeRestricted(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func hasMagicHeader(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: HistoryCipher.magicHeader.count)) ?? Data()
        return header == HistoryCipher.magicHeader
    }

    private func flavorURL(_ id: UUID) -> URL {
        flavorsDir.appendingPathComponent(id.uuidString + ".plist")
    }
}
