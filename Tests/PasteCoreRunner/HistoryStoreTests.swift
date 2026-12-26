import Foundation
import PasteCore

private func makeTempPersistence() throws -> Persistence {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("PasteDeckTests-\(UUID().uuidString)", isDirectory: true)
    return try Persistence(rootURL: root)
}

private func textContent(_ text: String, app: String? = "TestApp") -> CapturedContent {
    CapturedContent(
        flavors: [CaptureRules.plainTextType: Data(text.utf8)],
        sourceAppName: app,
        sourceAppBundleID: "com.example.test"
    )
}

func runHistoryStoreTests(_ t: TestHarness) {
    print("HistoryStore:")

    t.run("既定では 500 件・30 日まで残し、それより古いものは消す") { t in
        let day: TimeInterval = 86_400
        let store = HistoryStore(persistence: try makeTempPersistence())
        t.expect(store.policy == RetentionPolicy(maxItems: 500, maxAge: 30 * day), "既定は 500 件・30 日")
        let now = Date()
        store.ingest(textContent("31 日前"), at: now.addingTimeInterval(-31 * day))
        store.ingest(textContent("29 日前"), at: now.addingTimeInterval(-29 * day))
        store.updatePolicy(store.policy, now: now)
        t.expect(store.items.map(\.preview) == ["29 日前"], "30 日を過ぎたものだけが消える")
    }

    t.run("取り込んだアイテムは先頭に追加される") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("hello"))
        store.ingest(textContent("world"))
        t.expect(store.items.count == 2, "2 件登録される")
        t.expect(store.items[0].preview == "world", "新しい方が先頭")
        t.expect(store.items[0].kind == .text, "kind は text")
        t.expect(store.items[0].charCount == 5, "文字数が記録される")
    }

    t.run("同一内容の再コピーは先頭へ移動し ID とピンを保持する") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("first"))
        store.ingest(textContent("second"))
        let original = store.items[1]
        store.togglePin(original.id)

        store.ingest(textContent("first"))
        t.expect(store.items.count == 2, "重複は増えない")
        t.expect(store.items[0].id == original.id, "既存アイテムの ID を保持")
        t.expect(store.items[0].isPinned, "ピン状態を保持")
    }

    t.run("同一内容を別のコピー元から取り込むとコピー元が差し替わる") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("共有された文章", app: "Safari"))

        // OCR は bundleID を持たない。名前だけ差し替えると Safari のアイコンが残る
        store.ingest(CapturedContent(
            flavors: [CaptureRules.plainTextType: Data("共有された文章".utf8)],
            sourceAppName: "画面読み取り"
        ))
        t.expect(store.items.count == 1, "重複は増えない")
        t.expect(store.items[0].sourceAppName == "画面読み取り", "最後のコピー元になる")
        t.expect(store.items[0].sourceAppBundleID == nil, "名前と bundleID は対で差し替わる")
    }

    t.run("コピー元不明の再コピーでは既存のコピー元を残す") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("メモ", app: "Safari"))

        store.ingest(CapturedContent(flavors: [CaptureRules.plainTextType: Data("メモ".utf8)]))
        t.expect(store.items[0].sourceAppName == "Safari", "分からない値で上書きしない")
        t.expect(store.items[0].sourceAppBundleID == "com.example.test", "bundleID も残る")
    }

    t.run("上限超過時はピン留め以外の最古アイテムから削除される") { t in
        let store = HistoryStore(
            persistence: try makeTempPersistence(),
            policy: RetentionPolicy(maxItems: 3, maxAge: nil)
        )
        store.ingest(textContent("one"))
        store.togglePin(store.items[0].id)
        store.ingest(textContent("two"))
        store.ingest(textContent("three"))
        store.ingest(textContent("four"))

        t.expect(store.items.count == 3, "上限でトリムされる")
        let previews = store.items.map(\.preview)
        t.expect(previews.contains("one"), "ピン留めは残る")
        t.expect(!previews.contains("two"), "最古の未ピンが消える")
        t.expect(previews.contains("three") && previews.contains("four"), "新しいものは残る")
    }

    t.run("削除でアイテムと実データが消える") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("to delete"))
        let id = try t.require(store.items.first?.id, "アイテムが存在する")
        t.expect(store.flavors(for: id) != nil, "実データが保存されている")

        store.delete(id)
        t.expect(store.items.isEmpty, "アイテムが消える")
        t.expect(store.flavors(for: id) == nil, "実データも消える")
    }

    t.run("未ピン消去はピン留めを残す") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("keep"))
        store.togglePin(try t.require(store.items.first?.id, "keep が存在"))
        store.ingest(textContent("discard"))

        store.clearUnpinned()
        t.expect(store.items.map(\.preview) == ["keep"], "ピン留めのみ残る")
    }

    t.run("履歴はストアを作り直しても復元される") { t in
        let persistence = try makeTempPersistence()
        let store1 = HistoryStore(persistence: persistence)
        store1.ingest(textContent("persisted"))
        store1.togglePin(try t.require(store1.items.first?.id, "アイテムが存在"))

        let store2 = HistoryStore(persistence: persistence)
        t.expect(store2.items == store1.items, "インデックスが一致する")
        let id = try t.require(store2.items.first?.id, "復元後のアイテム")
        t.expect(store2.flavors(for: id) != nil, "実データも読める")
    }

    t.run("リンクと画像の取り込み") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("https://example.com"))
        t.expect(store.items[0].kind == .link, "URL は link")

        let imageContent = CapturedContent(
            flavors: ["public.png": Data([0x89, 0x50, 0x4E, 0x47])],
            imageSizeLabel: "10 × 10"
        )
        store.ingest(imageContent)
        t.expect(store.items[0].kind == .image, "画像は image")
        t.expect(store.items[0].preview == "画像 10 × 10", "サイズラベル付きプレビュー")
    }

    t.run("moveToFront で並び替えられる") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("a"))
        store.ingest(textContent("b"))
        let last = try t.require(store.items.last, "末尾アイテム")

        store.moveToFront(last.id)
        t.expect(store.items[0].id == last.id, "先頭へ移動する")
    }

    t.run("保持期間を過ぎた未ピンアイテムは削除される") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        let oldDate = Date(timeIntervalSinceNow: -3600)
        store.ingest(textContent("expired"), at: oldDate)
        store.ingest(textContent("old but pinned"), at: oldDate)
        store.togglePin(try t.require(store.items.first?.id, "ピン対象が存在"))
        store.ingest(textContent("fresh"))
        let expiredID = try t.require(store.items.last?.id, "期限切れ対象が存在")

        store.updatePolicy(RetentionPolicy(maxItems: nil, maxAge: 1800))
        let previews = store.items.map(\.preview)
        t.expect(!previews.contains("expired"), "期限切れの未ピンは消える")
        t.expect(previews.contains("old but pinned"), "期限切れでもピン留めは残る")
        t.expect(previews.contains("fresh"), "期限内は残る")
        t.expect(store.flavors(for: expiredID) == nil, "期限切れの実データも消える")
    }

    t.run("件数無制限にすると上限トリムされない") { t in
        let store = HistoryStore(
            persistence: try makeTempPersistence(),
            policy: RetentionPolicy(maxItems: 2, maxAge: nil)
        )
        store.ingest(textContent("one"))
        store.ingest(textContent("two"))
        store.ingest(textContent("three"))
        t.expect(store.items.count == 2, "上限 2 でトリムされる")

        store.updatePolicy(RetentionPolicy(maxItems: nil, maxAge: nil))
        store.ingest(textContent("four"))
        store.ingest(textContent("five"))
        t.expect(store.items.count == 4, "無制限なら増え続ける")
    }

    t.run("起動時にも保持ポリシーが適用される") { t in
        let persistence = try makeTempPersistence()
        let store1 = HistoryStore(persistence: persistence)
        store1.ingest(textContent("stale"), at: Date(timeIntervalSinceNow: -3600))
        store1.ingest(textContent("recent"))

        let store2 = HistoryStore(
            persistence: persistence,
            policy: RetentionPolicy(maxItems: nil, maxAge: 1800)
        )
        t.expect(store2.items.map(\.preview) == ["recent"], "期限切れは起動時に整理される")
    }

    t.run("削除した項目を、元の位置とピン留めと中身のまま戻せる") { t in
        let persistence = try makeTempPersistence()
        let store = HistoryStore(persistence: persistence)
        ["a", "b", "c"].forEach { store.ingest(textContent($0)) }
        let target = store.items[1]
        store.togglePin(target.id)

        let deleted = try t.require(store.delete(target.id), "消した項目が返る")
        t.expect(store.items.map(\.preview) == ["c", "a"], "一覧から消える")
        t.expect(store.flavors(for: target.id) == nil, "実データもディスクから消える")

        t.expect(store.restore(deleted) == target.id, "戻した項目の ID が返る")
        t.expect(store.items.map(\.preview) == ["c", "b", "a"], "元の位置に戻る")
        t.expect(store.items[1].isPinned, "ピン留めも戻る")
        t.expect(store.flavors(for: target.id)?[CaptureRules.plainTextType] == Data("b".utf8), "中身も戻る")
        t.expect(persistence.loadIndex().map(\.preview) == ["c", "b", "a"], "保存済みの一覧にも戻る")
    }

    t.run("続けて削除した項目を、新しい順に戻すと元の並びになる") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        ["a", "b", "c"].forEach { store.ingest(textContent($0)) }
        let first = try t.require(store.delete(store.items[2].id), "a を消す")
        let second = try t.require(store.delete(store.items[1].id), "b を消す")
        _ = store.restore(second)
        _ = store.restore(first)
        t.expect(store.items.map(\.preview) == ["c", "b", "a"], "末尾の項目も元の位置に戻る")
    }

    t.run("削除後に同じ内容をコピーし直していたら、二重にせずピン留めだけ引き継ぐ") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("a"))
        store.togglePin(store.items[0].id)
        let deleted = try t.require(store.delete(store.items[0].id), "消した項目が返る")
        store.ingest(textContent("a"))
        t.expect(store.restore(deleted) == store.items[0].id, "コピーし直した項目の ID が返る")
        t.expect(store.items.count == 1 && store.items[0].isPinned, "1 件のままピン留めになる")
    }

    t.run("シークレットモードをまたいだ項目は戻さない") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(textContent("通常"))
        let normal = try t.require(store.delete(store.items[0].id), "通常の項目を消す")
        store.beginTemporaryMode()
        t.expect(store.restore(normal) == nil && store.items.isEmpty, "通常の項目はシークレットに入らない")

        store.ingest(textContent("秘密"))
        let secret = try t.require(store.delete(store.items[0].id), "シークレットの項目を消す")
        t.expect(store.restore(secret) != nil, "同じモードの中では戻せる")
        t.expect(store.flavors(for: secret.item.id) != nil, "メモリ上の中身も戻る")
        let again = try t.require(store.delete(secret.item.id), "もう一度消す")
        store.endTemporaryMode()
        t.expect(store.restore(again) == nil && store.items.isEmpty, "シークレットの項目は通常に入らない")
    }

    t.run("無い項目を削除しても何も返らない") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        t.expect(store.delete(UUID()) == nil, "nil が返る")
    }
}
