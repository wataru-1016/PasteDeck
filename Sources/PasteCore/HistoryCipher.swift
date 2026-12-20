import CryptoKit
import Foundation

/// 履歴ファイル（`items.json` / `flavors/*.plist`）を AES-256-GCM で暗号化・復号する（純粋関数・テスト対象）。
///
/// 先頭にマジックヘッダを付けることで、平文と暗号文を拡張子に頼らず判別し、
/// 移行中や復号不能時でもデータを誤って破損扱いしないようにする
public struct HistoryCipher: Sendable {
    /// 暗号化済みデータの先頭 8 バイト（`"PDCKENC\x01"`）
    public static let magicHeader = Data([0x50, 0x44, 0x43, 0x4B, 0x45, 0x4E, 0x43, 0x01])
    public static let keyByteCount = 32

    public enum CipherError: Error, Equatable {
        case invalidKeyLength
        case invalidFormat
        case encryptionFailed
        case decryptionFailed
    }

    private let key: SymmetricKey

    public init(keyData: Data) throws {
        guard keyData.count == Self.keyByteCount else {
            throw CipherError.invalidKeyLength
        }
        self.key = SymmetricKey(data: keyData)
    }

    /// 256-bit のランダム鍵を生成する
    public static func generateKeyData() -> Data {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0) }
    }

    /// 先頭バイトがマジックヘッダと一致するか判定する
    public static func isEncrypted(_ data: Data) -> Bool {
        data.starts(with: magicHeader)
    }

    public func encrypt(_ plaintext: Data) throws -> Data {
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.seal(plaintext, using: key)
        } catch {
            throw CipherError.encryptionFailed
        }
        guard let combined = sealedBox.combined else {
            throw CipherError.encryptionFailed
        }
        var output = Data(capacity: Self.magicHeader.count + combined.count)
        output.append(Self.magicHeader)
        output.append(combined)
        return output
    }

    public func decrypt(_ data: Data) throws -> Data {
        guard Self.isEncrypted(data) else {
            throw CipherError.invalidFormat
        }
        let payload = data.subdata(in: Self.magicHeader.count..<data.count)
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(combined: payload)
        } catch {
            throw CipherError.invalidFormat
        }
        do {
            return try AES.GCM.open(sealedBox, using: key)
        } catch {
            throw CipherError.decryptionFailed
        }
    }
}
