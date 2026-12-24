import Foundation

public enum ScreenshotRules {
    public static func location(_ value: String?, home: String = NSHomeDirectory()) -> URL {
        let path = value.flatMap { $0.isEmpty ? nil : $0 } ?? "~/Desktop"
        let expanded: String
        if path == "~" { expanded = home }
        else if path.hasPrefix("~/") { expanded = home + String(path.dropFirst()) }
        else { expanded = path }
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    public static func screenshotTarget(screenshot: String?, fallback: String?) -> String? {
        screenshot ?? fallback
    }

    public static func isFileTarget(_ target: String?) -> Bool {
        target == nil || target == "file"
    }

    /// 保存先がクリップボードか。撮った画像は通常のコピーとして履歴に入るので、フォルダを見張れなくても問題ない
    public static func isClipboardTarget(_ target: String?) -> Bool {
        target == "clipboard"
    }

    public static func imageType(_ type: String?) -> String {
        (type ?? "png").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isCandidate(_ url: URL) -> Bool {
        !url.lastPathComponent.hasPrefix(".") && CaptureRules.isImageFile(url)
    }

    /// 書き込み途中の更新時刻が変わっても同じファイルとして扱う。
    public static func key(path: String, inode: UInt64) -> String {
        "\(path)\u{0}\(inode)"
    }
}
