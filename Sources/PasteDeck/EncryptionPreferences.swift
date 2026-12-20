import Foundation

/// 履歴暗号化の有効 / 無効設定（UserDefaults）
enum EncryptionPreferences {
    private static let enabledKey = "privacy.encryptionEnabled"

    /// 未設定時の既定値は有効
    static func loadEnabled() -> Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func save(enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }
}
