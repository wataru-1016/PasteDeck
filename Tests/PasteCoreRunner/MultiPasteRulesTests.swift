import Foundation
import PasteCore

func runMultiPasteRulesTests(_ t: TestHarness) {
    print("MultiPasteRules:")
    let a = UUID(), b = UUID(), c = UUID()
    func item(_ id: UUID, _ kind: ItemKind) -> ClipboardItem {
        ClipboardItem(id: id, kind: kind, preview: "", charCount: nil, fileURLs: nil,
                      sourceAppName: nil, sourceAppBundleID: nil, createdAt: Date(),
                      isPinned: false, byteSize: 0, contentHash: "")
    }
    t.run("選択の追加と解除は順序を保つ") { t in
        t.expect(MultiPasteRules.toggled(a, in: []) == [a], "空の選択へ追加")
        t.expect(MultiPasteRules.toggled(c, in: [a, b]) == [a, b, c], "末尾へ追加")
        t.expect(MultiPasteRules.toggled(a, in: [a, b]) == [b], "既存を解除")
    }
    t.run("削除された項目だけ除く") { t in
        t.expect(MultiPasteRules.pruned([a, b, c], existingIDs: [a, c]) == [a, c], "順序を保つ")
        t.expect(MultiPasteRules.pruned([a], existingIDs: []) == [], "存在しなければ空")
        t.expect(MultiPasteRules.pruned([], existingIDs: [a]) == [], "空のまま")
    }
    t.run("選択順は 1 始まり") { t in
        t.expect(MultiPasteRules.orderNumber(of: b, in: [a, b]) == 2, "2 番目")
        t.expect(MultiPasteRules.orderNumber(of: c, in: [a, b]) == nil, "未選択")
    }
    t.run("選択中の項目をつかむとまとめて、選んでいない項目をつかむとそれだけを運ぶ") { t in
        t.expect(MultiPasteRules.draggedIDs(grabbing: a, in: [c, a, b]) == [c, a, b], "選んだ順のまま全件")
        t.expect(MultiPasteRules.draggedIDs(grabbing: c, in: [a, b]) == [c], "選んでいない項目")
        t.expect(MultiPasteRules.draggedIDs(grabbing: a, in: [a]) == [a], "1 件だけ選択")
        t.expect(MultiPasteRules.draggedIDs(grabbing: a, in: []) == [a], "選択なし")
    }
    t.run("空と単体の貼り付け") { t in
        t.expect(MultiPasteRules.plan(for: []) == nil, "空")
        for kind in ItemKind.allCases {
            t.expect(MultiPasteRules.plan(for: [item(a, kind)]) == .single(a), "単体 \(kind)")
        }
    }
    t.run("複数項目の構成による貼り付け") { t in
        t.expect(MultiPasteRules.plan(for: [item(a, .text), item(b, .link)]) == .joinedText(ids: [a, b]), "文字とリンク")
        t.expect(MultiPasteRules.plan(for: [item(a, .text), item(b, .text)]) == .joinedText(ids: [a, b]), "文字のみ")
        t.expect(MultiPasteRules.plan(for: [item(a, .image), item(b, .fileList)]) == .fileGroup(ids: [a, b]), "画像とファイル")
        t.expect(MultiPasteRules.plan(for: [item(a, .fileList), item(b, .fileList)]) == .fileGroup(ids: [a, b]), "ファイルのみ")
        for textKind in [ItemKind.text, .link] {
            for fileKind in [ItemKind.image, .fileList] {
                t.expect(MultiPasteRules.plan(for: [item(a, textKind), item(b, fileKind)]) == .sequential(ids: [a, b]), "混在")
                t.expect(MultiPasteRules.plan(for: [item(b, fileKind), item(a, textKind)]) == .sequential(ids: [b, a]), "逆順の混在")
            }
        }
    }
    t.run("文字列を指定した区切りで連結") { t in
        t.expect(MultiPasteRules.joinTexts([]) == "", "空")
        t.expect(MultiPasteRules.joinTexts(["a", "", "b"]) == "a\n\nb", "改行と空文字")
        t.expect(MultiPasteRules.joinTexts(["a", "b"], separator: ",") == "a,b", "指定した区切り")
    }
    t.run("履歴移動順を反転") { t in
        t.expect(MultiPasteRules.moveToFrontOrder(for: [a, b, c]) == [c, b, a], "逆順")
        t.expect(MultiPasteRules.moveToFrontOrder(for: []) == [], "空")
    }
    t.run("URL の重複を除いて順序を保つ") { t in
        t.expect(MultiPasteRules.deduplicatedURLStrings(["a", "b", "a", "c", "b"]) == ["a", "b", "c"], "最初の出現順")
        t.expect(MultiPasteRules.deduplicatedURLStrings([]) == [], "空")
        t.expect(MultiPasteRules.deduplicatedURLStrings(["a", "b"]) == ["a", "b"], "重複なし")
    }
}
