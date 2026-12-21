import Foundation
import PasteCore

/// 取り込み除外アプリ一覧の永続化（UserDefaults）
enum ExcludedAppPreferences {
    private static let appsKey = "privacy.excludedApps"

    static func load() -> [ExcludedApp] {
        guard let data = UserDefaults.standard.data(forKey: appsKey),
              let apps = try? JSONDecoder().decode([ExcludedApp].self, from: data)
        else { return [] }
        return apps
    }

    static func save(_ apps: [ExcludedApp]) {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        UserDefaults.standard.set(data, forKey: appsKey)
    }
}
