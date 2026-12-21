import Foundation

/// バックグラウンドスレッドから安全に flavor を読み込むためのリーダー。
/// シークレットモードではメモリ上のストア、通常モードでは現在の `Persistence` を参照する
public struct FlavorReader: Sendable {
    private let loader: @Sendable (UUID) -> [String: Data]?

    public init(_ loader: @escaping @Sendable (UUID) -> [String: Data]?) {
        self.loader = loader
    }

    public func loadFlavors(id: UUID) -> [String: Data]? {
        loader(id)
    }
}

/// シークレットモード用のスレッドセーフなメモリ内 flavor ストア
public final class MemoryFlavorStore: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: [String: Data]] = [:]

    public init() {}

    public func save(_ flavors: [String: Data], id: UUID) {
        lock.lock()
        storage[id] = flavors
        lock.unlock()
    }

    public func load(id: UUID) -> [String: Data]? {
        lock.lock()
        let value = storage[id]
        lock.unlock()
        return value
    }

    public func delete(id: UUID) {
        lock.lock()
        storage.removeValue(forKey: id)
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

/// 暗号化 ON/OFF 切替時に `Persistence` を安全に差し替えるためのボックス
internal final class PersistenceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Persistence

    init(_ value: Persistence) {
        self.value = value
    }

    var current: Persistence {
        lock.lock()
        let current = value
        lock.unlock()
        return current
    }

    func update(_ newValue: Persistence) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}
