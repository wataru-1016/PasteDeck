import Foundation

/// クリップボード取り込みから除外するアプリの設定エントリ
public struct ExcludedApp: Codable, Identifiable, Equatable, Sendable {
    public let bundleID: String
    public let name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// 除外アプリ判定と一覧編集の純粋ロジック（テスト対象）
public enum ExcludedAppRules {
    public static func normalizedBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func bundleIDSet(from apps: [ExcludedApp]) -> Set<String> {
        Set(
            apps
                .map { normalizedBundleID($0.bundleID) }
                .filter { !$0.isEmpty }
        )
    }

    public static func shouldExclude(bundleID: String?, excludedBundleIDs: Set<String>) -> Bool {
        guard let bundleID, !excludedBundleIDs.isEmpty else { return false }
        let normalized = normalizedBundleID(bundleID)
        guard !normalized.isEmpty else { return false }
        if excludedBundleIDs.contains(normalized) { return true }
        return excludedBundleIDs.contains { normalizedBundleID($0) == normalized }
    }

    /// 重複・空 ID・無視対象（自アプリ等）を弾いて追加し、表示名 → Bundle ID 順で整列する
    public static func adding(
        _ app: ExcludedApp,
        to apps: [ExcludedApp],
        ignoringBundleID: String? = nil
    ) -> [ExcludedApp] {
        let normalized = normalizedBundleID(app.bundleID)
        guard !normalized.isEmpty else { return apps }
        if let ignoringBundleID, normalizedBundleID(ignoringBundleID) == normalized {
            return apps
        }
        if apps.contains(where: { normalizedBundleID($0.bundleID) == normalized }) {
            return apps
        }
        let cleaned = ExcludedApp(
            bundleID: app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            name: app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return (apps + [cleaned]).sorted { lhs, rhs in
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return normalizedBundleID(lhs.bundleID) < normalizedBundleID(rhs.bundleID)
        }
    }

    public static func removing(bundleID: String, from apps: [ExcludedApp]) -> [ExcludedApp] {
        let normalized = normalizedBundleID(bundleID)
        return apps.filter { normalizedBundleID($0.bundleID) != normalized }
    }
}
