import Foundation
import PasteCore

private func makeTempRoot() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("PasteDeckPrivacyTests-\(UUID().uuidString)", isDirectory: true)
}

private func makeCipher() throws -> HistoryCipher {
    try HistoryCipher(keyData: HistoryCipher.generateKeyData())
}

private func textContent(_ text: String, app: String = "TestApp", bundleID: String = "com.example.test") -> CapturedContent {
    CapturedContent(
        flavors: [CaptureRules.plainTextType: Data(text.utf8)],
        sourceAppName: app,
        sourceAppBundleID: bundleID
    )
}

func runPrivacyTests(_ t: TestHarness) {
    print("HistoryCipher:")

    t.run("鍵長が 32 バイト以外ならエラーになる") { t in
        var threwShort = false
        do {
            _ = try HistoryCipher(keyData: Data(repeating: 0x01, count: 16))
        } catch let error as HistoryCipher.CipherError {
            threwShort = (error == .invalidKeyLength)
        }
        t.expect(threwShort, "16 バイトは invalidKeyLength")

        var threwLong = false
        do {
            _ = try HistoryCipher(keyData: Data(repeating: 0x01, count: 33))
        } catch let error as HistoryCipher.CipherError {
            threwLong = (error == .invalidKeyLength)
        }
        t.expect(threwLong, "33 バイトは invalidKeyLength")
    }

    t.run("暗号化・復号ラウンドトリップとマジックヘッダ判定") { t in
        let cipher = try makeCipher()
        let plain = Data("秘密のクリップボード内容 123".utf8)
        let encrypted1 = try cipher.encrypt(plain)
        let encrypted2 = try cipher.encrypt(plain)

        t.expect(HistoryCipher.isEncrypted(encrypted1), "暗号文はマジックヘッダを持つ")
        t.expect(!HistoryCipher.isEncrypted(plain), "平文はマジックヘッダを持たない")
        t.expect(encrypted1 != encrypted2, "ランダム Nonce により毎回異なる暗号文になる")
        t.expect(try cipher.decrypt(encrypted1) == plain, "復号すると元の平文に戻る")
        t.expect(try cipher.decrypt(encrypted2) == plain, "2 回目の暗号文も復号できる")
    }

    t.run("別鍵・改ざん・非暗号データは復号に失敗する") { t in
        let cipher1 = try makeCipher()
        let cipher2 = try makeCipher()
        let encrypted = try cipher1.encrypt(Data("secret".utf8))

        var wrongKeyFailed = false
        do {
            _ = try cipher2.decrypt(encrypted)
        } catch let error as HistoryCipher.CipherError {
            wrongKeyFailed = (error == .decryptionFailed)
        }
        t.expect(wrongKeyFailed, "別鍵では decryptionFailed")

        var tampered = encrypted
        tampered[tampered.count - 1] ^= 0xFF
        var tamperFailed = false
        do {
            _ = try cipher1.decrypt(tampered)
        } catch let error as HistoryCipher.CipherError {
            tamperFailed = (error == .decryptionFailed)
        }
        t.expect(tamperFailed, "改ざん検知で decryptionFailed")

        var formatFailed = false
        do {
            _ = try cipher1.decrypt(Data("plain".utf8))
        } catch let error as HistoryCipher.CipherError {
            formatFailed = (error == .invalidFormat)
        }
        t.expect(formatFailed, "マジックヘッダ無しは invalidFormat")
    }

    print("Persistence（暗号化）:")

    t.run("暗号化保存ではディスクに平文が出ず、同じ鍵で復元できる") { t in
        let root = makeTempRoot()
        let cipher = try makeCipher()
        let persistence = try Persistence(rootURL: root, cipher: cipher)
        let secret = "sk-test-secret-value-999"
        let store = HistoryStore(persistence: persistence)
        store.ingest(textContent(secret))

        let id = try t.require(store.items.first?.id, "アイテムが保存される")
        let indexRaw = try Data(contentsOf: root.appendingPathComponent("items.json"))
        let flavorRaw = try Data(contentsOf: root.appendingPathComponent("flavors/\(id.uuidString).plist"))

        t.expect(HistoryCipher.isEncrypted(indexRaw), "items.json が暗号化されている")
        t.expect(HistoryCipher.isEncrypted(flavorRaw), "flavor plist が暗号化されている")
        t.expect(indexRaw.range(of: Data(secret.utf8)) == nil, "items.json に平文が含まれない")
        t.expect(flavorRaw.range(of: Data(secret.utf8)) == nil, "flavor plist に平文が含まれない")
        t.expect(Persistence.hasEncryptedData(at: root), "hasEncryptedData が true を返す")

        let reloaded = HistoryStore(persistence: try Persistence(rootURL: root, cipher: cipher))
        t.expect(reloaded.items.map(\.preview) == [secret], "同じ鍵でインデックス復元")
        let loadedData = reloaded.flavors(for: id)?[CaptureRules.plainTextType]
        t.expect(loadedData == Data(secret.utf8), "同じ鍵で flavor 復元")
    }

    t.run("復号不能時は items.corrupt.json へ退避されず pruneFlavors でも消えない") { t in
        let root = makeTempRoot()
        let cipher1 = try makeCipher()
        let cipher2 = try makeCipher()
        let store1 = HistoryStore(persistence: try Persistence(rootURL: root, cipher: cipher1))
        store1.ingest(textContent("protected"))
        let id = try t.require(store1.items.first?.id, "保存済みアイテム")
        let flavorURL = root.appendingPathComponent("flavors/\(id.uuidString).plist")
        let indexURL = root.appendingPathComponent("items.json")
        let corruptURL = root.appendingPathComponent("items.corrupt.json")

        let wrongPersistence = try Persistence(rootURL: root, cipher: cipher2)
        t.expect(!wrongPersistence.canReadIndex(), "別鍵では canReadIndex が false")
        t.expect(wrongPersistence.loadIndex().isEmpty, "別鍵では空配列を返す")
        t.expect(FileManager.default.fileExists(atPath: indexURL.path), "items.json が残っている")
        t.expect(!FileManager.default.fileExists(atPath: corruptURL.path), "items.corrupt.json に退避されない")
        wrongPersistence.pruneFlavors(keeping: [])
        t.expect(FileManager.default.fileExists(atPath: flavorURL.path), "pruneFlavors で flavor が消されない")

        let plainPersistence = try Persistence(rootURL: root, cipher: nil)
        t.expect(!plainPersistence.canReadIndex(), "鍵なしでも canReadIndex が false")
        t.expect(plainPersistence.loadIndex().isEmpty, "鍵なしでも空配列を返す")
        t.expect(!FileManager.default.fileExists(atPath: corruptURL.path), "鍵なしでも退避されない")
        plainPersistence.pruneFlavors(keeping: [])
        t.expect(FileManager.default.fileExists(atPath: flavorURL.path), "鍵なしでも flavor が消されない")

        let storeWithWrongKey = HistoryStore(persistence: wrongPersistence)
        t.expect(storeWithWrongKey.items.isEmpty, "別鍵の HistoryStore は空で起動")
        t.expect(FileManager.default.fileExists(atPath: flavorURL.path), "HistoryStore 起動後も flavor が残る")
    }

    t.run("平文から暗号化、暗号化から平文への一括変換が冪等に動く") { t in
        let root = makeTempRoot()
        let plainPersistence = try Persistence(rootURL: root, cipher: nil)
        let store = HistoryStore(persistence: plainPersistence)
        store.ingest(textContent("migrate me"))
        let id = try t.require(store.items.first?.id, "保存済みアイテム")
        let indexURL = root.appendingPathComponent("items.json")
        let flavorURL = root.appendingPathComponent("flavors/\(id.uuidString).plist")

        t.expect(!Persistence.hasEncryptedData(at: root), "最初は平文のみ")

        let cipher = try makeCipher()
        let encryptedPersistence = try Persistence(rootURL: root, cipher: cipher)
        // 変換前でも暗号化 persistence から透過的に平文を読める
        t.expect(encryptedPersistence.loadIndex().map(\.preview) == ["migrate me"], "平文インデックスを透過読込")
        t.expect(encryptedPersistence.loadFlavors(id: id)?[CaptureRules.plainTextType] == Data("migrate me".utf8), "平文 flavor を透過読込")

        // 平文 -> 暗号化（2 回実行して冪等性も確認）
        try encryptedPersistence.migrateAllFiles(to: cipher)
        try encryptedPersistence.migrateAllFiles(to: cipher)
        t.expect(Persistence.hasEncryptedData(at: root), "暗号化済みと判定される")
        t.expect(HistoryCipher.isEncrypted(try Data(contentsOf: indexURL)), "items.json が暗号化済み")
        t.expect(HistoryCipher.isEncrypted(try Data(contentsOf: flavorURL)), "flavor が暗号化済み")

        // 暗号化 -> 平文（2 回実行して冪等性も確認）
        try encryptedPersistence.migrateAllFiles(to: nil)
        try encryptedPersistence.migrateAllFiles(to: nil)
        t.expect(!Persistence.hasEncryptedData(at: root), "復号後は平文のみ")
        t.expect(!HistoryCipher.isEncrypted(try Data(contentsOf: indexURL)), "items.json が平文")
        t.expect(!HistoryCipher.isEncrypted(try Data(contentsOf: flavorURL)), "flavor が平文")
        t.expect(plainPersistence.loadIndex().map(\.preview) == ["migrate me"], "復号後も内容一致")
        t.expect(plainPersistence.loadFlavors(id: id)?[CaptureRules.plainTextType] == Data("migrate me".utf8), "復号後も flavor 一致")
    }

    print("HistoryStore（シークレットモード）:")

    t.run("通常履歴を隠し、一時操作をディスクへ書かず、終了時に破棄して復元する") { t in
        let root = makeTempRoot()
        let persistence = try Persistence(rootURL: root)
        let store = HistoryStore(persistence: persistence)
        store.ingest(textContent("normal item"))
        let normalID = try t.require(store.items.first?.id, "通常アイテム")
        let indexSnapshot = try Data(contentsOf: root.appendingPathComponent("items.json"))

        store.beginTemporaryMode()
        t.expect(store.isTemporaryMode, "シークレットモードが ON")
        t.expect(store.items.isEmpty, "通常履歴が隠れる")

        store.ingest(textContent("temp secret"))
        let tempID = try t.require(store.items.first?.id, "一時アイテム")
        t.expect(store.items.map(\.preview) == ["temp secret"], "シークレット履歴に追加される")
        t.expect(store.flavors(for: tempID)?[CaptureRules.plainTextType] == Data("temp secret".utf8), "flavors(for:) で読める")
        t.expect(store.flavorReader.loadFlavors(id: tempID)?[CaptureRules.plainTextType] == Data("temp secret".utf8), "flavorReader で読める")
        t.expect(
            !FileManager.default.fileExists(atPath: root.appendingPathComponent("flavors/\(tempID.uuidString).plist").path),
            "一時アイテムはディスクに書かれない"
        )
        t.expect(try Data(contentsOf: root.appendingPathComponent("items.json")) == indexSnapshot, "items.json が書き換わらない")

        store.replaceText("temp edited", for: tempID)
        t.expect(store.items.map(\.preview) == ["temp edited"], "メモリ上で編集できる")
        store.togglePin(tempID)
        t.expect(store.items[0].isPinned, "メモリ上でピン留めできる")

        let discarded = store.endTemporaryMode()
        t.expect(!store.isTemporaryMode, "シークレットモードが OFF")
        t.expect(discarded == [tempID], "破棄 ID が返る")
        t.expect(store.items.map(\.id) == [normalID], "通常履歴が復元される")
        t.expect(store.flavors(for: tempID) == nil, "一時アイテムの実データが消えている")
        t.expect(store.flavorReader.loadFlavors(id: normalID)?[CaptureRules.plainTextType] == Data("normal item".utf8), "通常 flavorReader が戻る")
    }

    t.run("シークレットモード中に保持ポリシーを変えても復帰後に通常履歴へ反映される") { t in
        let root = makeTempRoot()
        let store = HistoryStore(persistence: try Persistence(rootURL: root))
        store.ingest(textContent("old item"), at: Date(timeIntervalSinceNow: -3600))
        store.ingest(textContent("fresh item"))

        store.beginTemporaryMode()
        store.updatePolicy(RetentionPolicy(maxItems: nil, maxAge: 1800))
        store.endTemporaryMode()

        t.expect(store.items.map(\.preview) == ["fresh item"], "復帰時に期限切れが整理される")
    }

    t.run("updatePersistence 後に既存の flavorReader が新しい Persistence を参照する") { t in
        let root = makeTempRoot()
        let plain = try Persistence(rootURL: root, cipher: nil)
        let store = HistoryStore(persistence: plain)
        let reader = store.flavorReader

        store.ingest(textContent("switch test"))
        let id = try t.require(store.items.first?.id, "保存済みアイテム")

        let cipher = try makeCipher()
        let encrypted = try Persistence(rootURL: root, cipher: cipher)
        store.updatePersistence(encrypted)
        try encrypted.migrateAllFiles(to: cipher)

        t.expect(store.persistence.isEncrypted, "persistence が差し替わっている")
        t.expect(reader.loadFlavors(id: id)?[CaptureRules.plainTextType] == Data("switch test".utf8), "既存 reader で暗号化後データを読める")
    }

    print("ExcludedAppRules:")

    t.run("正規化・大文字小文字無視・nil 判定") { t in
        let apps = [ExcludedApp(bundleID: "com.AgileBits.OnePassword7", name: "1Password")]
        let set = ExcludedAppRules.bundleIDSet(from: apps)

        t.expect(ExcludedAppRules.shouldExclude(bundleID: "com.agilebits.onepassword7", excludedBundleIDs: set), "小文字でも一致")
        t.expect(ExcludedAppRules.shouldExclude(bundleID: "  COM.AGILEBITS.ONEPASSWORD7  ", excludedBundleIDs: set), "空白・大文字でも一致")
        t.expect(!ExcludedAppRules.shouldExclude(bundleID: nil, excludedBundleIDs: set), "nil は除外しない")
        t.expect(!ExcludedAppRules.shouldExclude(bundleID: "com.apple.Safari", excludedBundleIDs: set), "未登録は除外しない")
        t.expect(!ExcludedAppRules.shouldExclude(bundleID: "com.apple.Safari", excludedBundleIDs: []), "空集合は除外しない")
    }

    t.run("追加の重複排除・自アプリ除外・ソート・削除") { t in
        var apps: [ExcludedApp] = []
        apps = ExcludedAppRules.adding(ExcludedApp(bundleID: "com.example.z", name: "Zeta"), to: apps)
        apps = ExcludedAppRules.adding(ExcludedApp(bundleID: "com.example.a", name: "alpha"), to: apps)
        apps = ExcludedAppRules.adding(ExcludedApp(bundleID: "COM.EXAMPLE.A", name: "Duplicate"), to: apps)
        apps = ExcludedAppRules.adding(
            ExcludedApp(bundleID: "com.wataruyamazaki.pastedeck", name: "PasteDeck"),
            to: apps,
            ignoringBundleID: "com.wataruyamazaki.pastedeck"
        )
        apps = ExcludedAppRules.adding(ExcludedApp(bundleID: "   ", name: "Empty"), to: apps)

        t.expect(apps.map(\.name) == ["alpha", "Zeta"], "名前順に並び重複・自アプリ・空 ID が除外される")

        apps = ExcludedAppRules.removing(bundleID: "COM.EXAMPLE.Z", from: apps)
        t.expect(apps.map(\.name) == ["alpha"], "大文字小文字を問わず削除できる")
    }

    print("PreviewRules（シークレットモード）:")

    t.run("シークレットモード中の空状態メッセージ") { t in
        let tempEmpty = PreviewRules.emptyStateMessage(
            query: "",
            pinnedOnly: false,
            kind: nil,
            isTemporaryMode: true
        )
        t.expect(tempEmpty.title == "シークレットモードです", "一時モードのタイトル")
        t.expect(tempEmpty.subtitle != nil, "説明文が付く")

        let normalEmpty = PreviewRules.emptyStateMessage(
            query: "",
            pinnedOnly: false,
            kind: nil,
            isTemporaryMode: false
        )
        t.expect(normalEmpty.title == "コピーした内容がここに並びます", "通常時は既存文言のまま")

        let tempSearch = PreviewRules.emptyStateMessage(
            query: "abc",
            pinnedOnly: false,
            kind: nil,
            isTemporaryMode: true
        )
        t.expect(tempSearch.title == "「abc」に一致する履歴はありません", "検索中は検索不一致文言")
    }
}
