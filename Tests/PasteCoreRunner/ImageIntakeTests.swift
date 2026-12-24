import Foundation
import PasteCore

func runImageIntakeTests(_ t: TestHarness) {
    print("ImageIntake:")
    t.run("保存先の既定値とチルダを展開する") { t in
        t.expect(ScreenshotRules.location(nil, home: "/tmp/home").path == "/tmp/home/Desktop", "既定は Desktop")
        t.expect(ScreenshotRules.location("~/Pictures", home: "/tmp/home").path == "/tmp/home/Pictures", "ホームを展開")
        t.expect(ScreenshotRules.location("~", home: "/tmp/home").path == "/tmp/home", "チルダ単体を展開")
        t.expect(ScreenshotRules.location("", home: "/tmp/home").path == "/tmp/home/Desktop", "空文字は既定値")
        t.expect(ScreenshotRules.location("/tmp/captures", home: "/tmp/home").path == "/tmp/captures", "絶対パスを保持")
    }
    t.run("保存先の種別と画像形式を判定する") { t in
        t.expect(ScreenshotRules.isFileTarget(nil), "未設定はファイル")
        t.expect(ScreenshotRules.isFileTarget("file"), "file は監視")
        t.expect(!ScreenshotRules.isFileTarget("clipboard"), "clipboard は監視しない")
        t.expect(ScreenshotRules.isClipboardTarget("clipboard"), "clipboard は通常のコピーで履歴に入る")
        t.expect(!ScreenshotRules.isClipboardTarget("mail"), "ほかのアプリへ送る保存先は履歴に入らない")
        t.expect(!ScreenshotRules.isClipboardTarget(nil), "未設定はクリップボードではない")
        t.expect(ScreenshotRules.imageType(" JPEG ") == "jpeg", "形式を正規化")
        t.expect(ScreenshotRules.isCandidate(URL(fileURLWithPath: "/tmp/A.PNG")), "画像を受け入れる")
        t.expect(!ScreenshotRules.isCandidate(URL(fileURLWithPath: "/tmp/.a.png")), "隠しファイルを除外")
        t.expect(!ScreenshotRules.isCandidate(URL(fileURLWithPath: "/tmp/a.pdf")), "PDF を除外")
        t.expect(!ScreenshotRules.isCandidate(URL(fileURLWithPath: "/tmp/a.mov")), "動画を除外")
        t.expect(ScreenshotRules.isCandidate(URL(fileURLWithPath: "/tmp/a.heic")), "HEIC を受け入れる")
    }
    t.run("スクリーンショットの保存先種別を優先する") { t in
        t.expect(ScreenshotRules.screenshotTarget(screenshot: "file", fallback: "clipboard") == "file", "スクリーンショットを優先")
        t.expect(ScreenshotRules.screenshotTarget(screenshot: "clipboard", fallback: "file") == "clipboard", "異なる設定でも優先")
        t.expect(ScreenshotRules.screenshotTarget(screenshot: nil, fallback: "file") == "file", "未設定なら共通設定")
        t.expect(ScreenshotRules.screenshotTarget(screenshot: nil, fallback: nil) == nil, "両方未設定")
    }
    t.run("画像のファイル名を検索し通常画像に影響しない") { t in
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ImageIntake-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(persistence: try Persistence(rootURL: root))
        store.ingest(CapturedContent(flavors: [CaptureRules.pngType: Data([1])], imageSizeLabel: "1920 × 1080", searchHint: "会議.png"))
        t.expect(store.items.first?.kind == .image, "画像として保存")
        t.expect(SearchFilter.apply(store.items, query: "会議", pinnedOnly: false).count == 1, "ファイル名で検索")
        t.expect(SearchFilter.apply(store.items, query: "画像", pinnedOnly: false).count == 1, "画像で検索")
        t.expect(SearchFilter.apply(store.items, query: "1920 × 1080", pinnedOnly: false).count == 1, "寸法で検索")
        store.ingest(CapturedContent(flavors: [CaptureRules.pngType: Data([1])], searchHint: "別名.png"))
        t.expect(SearchFilter.apply(store.items, query: "別名", pinnedOnly: false).count == 1, "再コピーのファイル名で検索")
        t.expect(SearchFilter.apply(store.items, query: "画像", pinnedOnly: false).count == 1, "再コピー後も画像で検索")
        t.expect(SearchFilter.apply(store.items, query: "1920 × 1080", pinnedOnly: false).count == 1, "再コピー後も寸法で検索")
        store.ingest(CapturedContent(flavors: [CaptureRules.pngType: Data([2])]))
        t.expect(store.items.first?.searchText == nil, "通常画像は検索ヒントなし")
    }
    t.run("重複判定キーはパスと inode を区別する") { t in
        let key = ScreenshotRules.key(path: "/a", inode: 1)
        t.expect(key == ScreenshotRules.key(path: "/a", inode: 1), "同一ファイル")
        t.expect(key != ScreenshotRules.key(path: "/b", inode: 1), "パスが異なる")
        t.expect(key != ScreenshotRules.key(path: "/a", inode: 2), "inode が異なる")
    }
}
