import Foundation
import PasteCore

private func makeTempPersistence() throws -> Persistence {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("PasteDeckTests-\(UUID().uuidString)", isDirectory: true)
    return try Persistence(rootURL: root)
}

private func makeItem(
    preview: String,
    kind: ItemKind = .text,
    ocrText: String? = nil,
    app: String? = "TestApp",
    fileURLs: [String]? = nil,
    isPinned: Bool = false
) -> ClipboardItem {
    ClipboardItem(
        id: UUID(),
        kind: kind,
        preview: preview,
        ocrText: ocrText,
        charCount: kind == .image ? nil : preview.count,
        fileURLs: fileURLs,
        sourceAppName: app,
        sourceAppBundleID: "com.example.test",
        createdAt: Date(timeIntervalSince1970: 1_000_000),
        isPinned: isPinned,
        byteSize: preview.utf8.count,
        contentHash: "\(kind.rawValue)-\(preview)-\(isPinned)"
    )
}

private func makeImageContent(bytes: [UInt8], sizeLabel: String = "100 × 80", app: String? = "Preview") -> CapturedContent {
    CapturedContent(
        flavors: [CaptureRules.pngType: Data(bytes)],
        sourceAppName: app,
        sourceAppBundleID: "com.apple.Preview",
        imageSizeLabel: sizeLabel
    )
}

func runPreviewAndFilterTests(_ t: TestHarness) {
    print("SearchFilter（種別）:")

    t.run("種別フィルターで各 ItemKind を絞り込める") { t in
        let text = makeItem(preview: "メモ", kind: .text)
        let link = makeItem(preview: "https://example.com", kind: .link)
        let image = makeItem(preview: "画像 100 × 80", kind: .image)
        let file = makeItem(
            preview: "doc.pdf",
            kind: .fileList,
            fileURLs: ["file:///tmp/doc.pdf"]
        )
        let items = [text, link, image, file]

        t.expect(SearchFilter.apply(items, query: "", pinnedOnly: false, kind: nil).count == 4, "nil は全件")
        t.expect(SearchFilter.apply(items, query: "", pinnedOnly: false, kind: .text) == [text], "テキストのみ")
        t.expect(SearchFilter.apply(items, query: "", pinnedOnly: false, kind: .link) == [link], "リンクのみ")
        t.expect(SearchFilter.apply(items, query: "", pinnedOnly: false, kind: .image) == [image], "画像のみ")
        t.expect(SearchFilter.apply(items, query: "", pinnedOnly: false, kind: .fileList) == [file], "ファイルのみ")
    }

    t.run("種別フィルター・ピン留め・検索語を合成できる") { t in
        let pinnedImageHit = makeItem(preview: "画像 1", kind: .image, ocrText: "エラー画面", isPinned: true)
        let unpinnedImageHit = makeItem(preview: "画像 2", kind: .image, ocrText: "エラー詳細", isPinned: false)
        let pinnedTextHit = makeItem(preview: "エラー対応メモ", kind: .text, isPinned: true)
        let pinnedImageMiss = makeItem(preview: "画像 3", kind: .image, ocrText: "設定画面", isPinned: true)
        let items = [pinnedImageHit, unpinnedImageHit, pinnedTextHit, pinnedImageMiss]

        let result = SearchFilter.apply(items, query: "えらー", pinnedOnly: true, kind: .image)
        t.expect(result == [pinnedImageHit], "ピン留め かつ 画像 かつ 検索一致のみ残る")
    }

    t.run("nextKind で順方向・逆方向に 1 周する") { t in
        var current: ItemKind? = nil
        var forward: [ItemKind?] = []
        for _ in 0...ItemKind.allCases.count {
            current = SearchFilter.nextKind(after: current)
            forward.append(current)
        }
        t.expect(
            forward == [.text, .link, .image, .fileList, nil],
            "順方向で nil → text → link → image → fileList → nil"
        )

        var backward: [ItemKind?] = []
        current = nil
        for _ in 0...ItemKind.allCases.count {
            current = SearchFilter.nextKind(after: current, reverse: true)
            backward.append(current)
        }
        t.expect(
            backward == [.fileList, .image, .link, .text, nil],
            "逆方向で nil → fileList → image → link → text → nil"
        )
    }

    print("ImageOCRSearch:")

    t.run("ocrSearchText はトリム・空文字保持・上限切り詰めを行う") { t in
        t.expect(CaptureRules.ocrSearchText("  \nテスト\n  ") == "テスト", "前後の空白と改行を落とす")
        t.expect(CaptureRules.ocrSearchText("   \n ") == "", "空白のみは解析済みマーカーとして空文字のまま返す")

        let long = String(repeating: "あ", count: CaptureRules.searchTextMaxLength + 200)
        let result = CaptureRules.ocrSearchText(long)
        t.expect(result.count == CaptureRules.searchTextMaxLength, "上限で切り詰める")
    }

    t.run("ocrText を持つ画像は画像内文字・従来ラベル・アプリ名で検索できる") { t in
        let image = makeItem(
            preview: "画像 1920 × 1080",
            kind: .image,
            ocrText: "ＥＲＲＯＲ サーバー接続エラー",
            app: "Preview"
        )
        t.expect(
            SearchFilter.apply([image], query: "error", pinnedOnly: false).count == 1,
            "全角大文字を半角小文字で検索できる"
        )
        t.expect(
            SearchFilter.apply([image], query: "えらー", pinnedOnly: false).count == 1,
            "カタカナをひらがなで検索できる"
        )
        t.expect(
            SearchFilter.apply([image], query: "画像", pinnedOnly: false).count == 1,
            "従来の画像ラベルでも検索できる"
        )
        t.expect(
            SearchFilter.apply([image], query: "preview", pinnedOnly: false).count == 1,
            "アプリ名でも検索できる"
        )
    }

    t.run("setOCRText で更新・永続化され、同一文字列では無駄な変化がない") { t in
        let persistence = try makeTempPersistence()
        let store1 = HistoryStore(persistence: persistence)
        store1.ingest(makeImageContent(bytes: [0x89, 0x50, 0x4E, 0x47]))
        let item = try t.require(store1.items.first, "画像アイテムが存在する")
        t.expect(item.ocrText == nil, "取り込み直後は未解析")

        store1.setOCRText("  ログイン画面\nエラー  ", for: item.id, expectedContentHash: item.contentHash)
        t.expect(store1.items[0].ocrText == "ログイン画面\nエラー", "トリムして保存される")
        t.expect(store1.items[0].createdAt == item.createdAt, "コピー時刻は変わらない")

        let store2 = HistoryStore(persistence: persistence)
        t.expect(store2.items[0].ocrText == "ログイン画面\nエラー", "再起動後も保持される")

        store2.setOCRText("  ログイン画面\nエラー  ", for: item.id, expectedContentHash: item.contentHash)
        t.expect(store2.items[0].ocrText == "ログイン画面\nエラー", "同内容の再設定も問題ない")
    }

    t.run("setOCRText は contentHash 不一致・存在しない ID・画像以外を無視する") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(CapturedContent(flavors: [CaptureRules.plainTextType: Data("メモ".utf8)]))
        let textItem = try t.require(store.items.first, "テキストアイテムが存在する")

        store.setOCRText("無視される", for: textItem.id, expectedContentHash: textItem.contentHash)
        t.expect(store.items[0].ocrText == nil, "テキストには設定しない")

        store.ingest(makeImageContent(bytes: [0x01, 0x02, 0x03]))
        let imageItem = try t.require(store.items.first, "画像アイテムが存在する")

        store.setOCRText("古い結果", for: imageItem.id, expectedContentHash: "wrong-hash")
        t.expect(store.items[0].ocrText == nil, "ハッシュ不一致なら更新しない")

        store.setOCRText("存在しない", for: UUID(), expectedContentHash: imageItem.contentHash)
        t.expect(store.items[0].ocrText == nil, "存在しない ID は無視する")
    }

    t.run("replaceImage で ocrText は nil にリセットされる") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        store.ingest(makeImageContent(bytes: [0x01, 0x02, 0x03]))
        let original = try t.require(store.items.first, "画像アイテムが存在する")
        store.setOCRText("秘密のパスワード", for: original.id, expectedContentHash: original.contentHash)
        t.expect(store.items[0].ocrText == "秘密のパスワード", "編集前は検索対象")

        store.replaceImage(Data([0x04, 0x05, 0x06]), pixelWidth: 100, pixelHeight: 80, for: original.id)
        t.expect(store.items[0].ocrText == nil, "上書き編集後は ocrText が消えて再解析待ちになる")
        t.expect(
            SearchFilter.apply(store.items, query: "パスワード", pinnedOnly: false).isEmpty,
            "隠した文字が検索に残らない"
        )
    }

    t.run("同一画像の再コピーでは既存の ocrText を維持する") { t in
        let store = HistoryStore(persistence: try makeTempPersistence())
        let image = makeImageContent(bytes: [0x0A, 0x0B, 0x0C])
        store.ingest(image)
        let original = try t.require(store.items.first, "画像アイテムが存在する")
        store.setOCRText("会議資料", for: original.id, expectedContentHash: original.contentHash)

        store.ingest(CapturedContent(flavors: [CaptureRules.plainTextType: Data("別のコピー".utf8)]))
        store.ingest(image)
        t.expect(store.items[0].id == original.id, "先頭へ移動する")
        t.expect(store.items[0].ocrText == "会議資料", "再コピーしても ocrText を保持する")
    }

    t.run("ocrText を知らない旧 items.json も破損せず読める") { t in
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PasteDeckTests-\(UUID().uuidString)", isDirectory: true)
        let persistence = try Persistence(rootURL: root)
        let legacyIndex = """
        {"version":1,"items":[{"byteSize":10,"contentHash":"img-hash",\
        "createdAt":776000000,"id":"11111111-2222-3333-4444-555555555556",\
        "isPinned":false,"kind":"image","preview":"画像 10 × 10","sourceAppName":"Preview"}]}
        """
        try Data(legacyIndex.utf8).write(to: root.appendingPathComponent("items.json"))

        let items = persistence.loadIndex()
        t.expect(items.count == 1, "1 件読める")
        t.expect(items.first?.ocrText == nil, "キーが無ければ nil になる")
    }

    print("PreviewRules:")

    t.run("displayText は上限以下ならそのまま、超過なら切り詰める") { t in
        let short = PreviewRules.displayText("短い文章")
        t.expect(short.text == "短い文章" && !short.isTruncated, "上限以下はそのまま")

        let exact = String(repeating: "a", count: PreviewRules.maxTextLength)
        let exactResult = PreviewRules.displayText(exact)
        t.expect(exactResult.text.count == PreviewRules.maxTextLength && !exactResult.isTruncated, "上限ちょうどは切り詰めない")

        let over = String(repeating: "b", count: PreviewRules.maxTextLength + 10)
        let overResult = PreviewRules.displayText(over)
        t.expect(overResult.text.count == PreviewRules.maxTextLength && overResult.isTruncated, "上限超過は先頭で切り詰める")
    }

    t.run("canOpenPreviewWithSpace はクエリ空かつアイテムありのみ true") { t in
        t.expect(PreviewRules.canOpenPreviewWithSpace(query: "", hasItems: true), "空クエリ＆ありで true")
        t.expect(!PreviewRules.canOpenPreviewWithSpace(query: " ", hasItems: true), "空白入力中は検索入力として扱う")
        t.expect(!PreviewRules.canOpenPreviewWithSpace(query: "abc", hasItems: true), "クエリ非空は false")
        t.expect(!PreviewRules.canOpenPreviewWithSpace(query: "", hasItems: false), "0 件は false")
    }

    t.run("emptyStateMessage は絞り込み条件に応じた文言を返す") { t in
        let plain = PreviewRules.emptyStateMessage(query: "", pinnedOnly: false, kind: nil)
        t.expect(plain.title == "コピーした内容がここに並びます", "条件なしのタイトル")
        t.expect(plain.subtitle != nil, "条件なしは補足付き")

        let pinned = PreviewRules.emptyStateMessage(query: "", pinnedOnly: true, kind: nil)
        t.expect(pinned.title == "ピン留めした項目はまだありません", "ピン留めのみ")

        let byKind = PreviewRules.emptyStateMessage(query: "", pinnedOnly: false, kind: .image)
        t.expect(byKind.title == "画像の履歴はまだありません", "種別のみ")

        let pinnedKind = PreviewRules.emptyStateMessage(query: "", pinnedOnly: true, kind: .link)
        t.expect(pinnedKind.title == "ピン留めしたリンクの履歴はありません", "ピン留め＋種別")

        let withQueryPlain = PreviewRules.emptyStateMessage(query: "メモ", pinnedOnly: false, kind: nil)
        t.expect(withQueryPlain.title == "「メモ」に一致する履歴はありません", "検索語あり")
        t.expect(withQueryPlain.subtitle == nil, "他フィルターなしなら補足なし")

        let withQueryFiltered = PreviewRules.emptyStateMessage(query: "メモ", pinnedOnly: false, kind: .image)
        t.expect(withQueryFiltered.subtitle != nil, "種別フィルター併用時は解除の案内あり")
    }
}
