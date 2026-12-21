import Foundation
import PasteCore
import Security

/// 履歴暗号化用のマスター鍵を macOS のログインキーチェーンへ保存・取得する。
///
/// ad-hoc 署名バイナリでは Data Protection Keychain（`kSecUseDataProtectionKeychain`）が
/// Entitlement 不足で失敗するため、通常のログインキーチェーン（`kSecClassGenericPassword`）を使う
enum KeychainKeyStore {
    private static let service = "com.wataruyamazaki.pastedeck.encryption"
    private static let account = "history-master-key-v1"
    private static let label = "PasteDeck 履歴暗号化キー"

    enum KeychainKeyError: Error {
        case userCanceledOrDenied(OSStatus)
        case unexpectedData
        case unhandled(OSStatus)

        var userMessage: String {
            switch self {
            case .userCanceledOrDenied:
                return "キーチェーンへのアクセスがキャンセルまたは拒否されました。"
            case .unexpectedData:
                return "キーチェーンに保存された鍵データが壊れています。"
            case .unhandled(let status):
                return "キーチェーンの操作に失敗しました（コード: \(status)）。"
            }
        }
    }

    /// 既存の鍵を読み込む。未登録（`errSecItemNotFound`）のときだけ `nil` を返し、
    /// 拒否・キャンセル等のエラーは必ずスローして新規鍵の上書き生成を防ぐ
    static func loadKey() throws -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == HistoryCipher.keyByteCount else {
                throw KeychainKeyError.unexpectedData
            }
            return data
        case errSecItemNotFound:
            return nil
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            throw KeychainKeyError.userCanceledOrDenied(status)
        default:
            throw KeychainKeyError.unhandled(status)
        }
    }

    /// 新しい鍵をキーチェーンへ追加する（既存の鍵を上書きしない）
    static func saveKey(_ keyData: Data) throws {
        guard keyData.count == HistoryCipher.keyByteCount else {
            throw KeychainKeyError.unexpectedData
        }
        let attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrLabel: label,
            kSecAttrComment: "PasteDeck のクリップボード履歴を暗号化するための鍵",
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData: keyData,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            return
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            throw KeychainKeyError.userCanceledOrDenied(status)
        default:
            throw KeychainKeyError.unhandled(status)
        }
    }

    /// 既存の鍵があれば返し、未登録のときだけ生成して保存する
    static func loadOrCreateKey() throws -> Data {
        if let existing = try loadKey() {
            return existing
        }
        let keyData = HistoryCipher.generateKeyData()
        try saveKey(keyData)
        return keyData
    }
}
