import CoreGraphics
import Foundation

/// 画像に書き込む文字のルール（純粋関数のみ・テスト対象）。
///
/// 入力欄・確定後の画面・保存した画像の 3 つは描く仕組みが違う。行の分け方と行送りを
/// それぞれに任せると食い違うため、ここで決めた値を 3 つとも使う
extension ImageEditRules {
    /// 1 行に書き込める文字数の上限
    public static let maxTextLength = 120
    /// 書き込める行数の上限
    public static let maxTextLines = 10
    /// 行送りの、文字の大きさに対する比率。macOS の本文（13pt に対して 16pt）と同じくらいにする
    private static let textLineHeightRatio: CGFloat = 1.25

    /// 行送り。1 行の高さでもある
    public static func textLineHeight(fontSize: CGFloat) -> CGFloat {
        fontSize * textLineHeightRatio
    }

    /// 押した点から、書き込む文字の左上を求める。
    /// 押した点は 1 行目の左端で、縦は行の中央になる（I 字のカーソルと同じ感覚で狙えるように）。
    /// 上下の端の近くを押したときは、1 行目が `bounds` で切れないよう内側へ寄せる
    public static func textOrigin(
        forPressedPoint point: CGPoint,
        fontSize: CGFloat,
        in bounds: CGRect
    ) -> CGPoint {
        let lineHeight = textLineHeight(fontSize: fontSize)
        // 1 行も収まらないほど低い範囲では、上端に揃える
        let lowest = max(bounds.maxY - lineHeight, bounds.minY)
        return CGPoint(x: point.x, y: min(max(point.y - lineHeight / 2, bounds.minY), lowest))
    }

    /// 改行で行に分ける。空の文字列は、空の 1 行として返す。
    /// `CharacterSet.newlines` で分けると CR+LF が 2 つの改行に数えられ、
    /// 貼り付けた文字が 1 行おきに空いてしまう
    public static func textLines(_ text: String) -> [String] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }

    /// 貼り付ける文字を、書き込める行数と文字数に切り詰め、改行を LF に揃える。
    /// どのみち確定するときに切られる分なので、入力欄に見せてから消すより先に切る
    public static func pastableText(_ text: String) -> String {
        textLines(text)
            .prefix(maxTextLines)
            .map { String($0.prefix(maxTextLength)) }
            .joined(separator: "\n")
    }

    /// 書き込む文字を整える。前後の空行と、行の終わりの空白を落とし、行数と文字数を上限で切る。
    /// 途中の空行と行頭の空白は、打ったとおりの並びを保つために残す。
    /// 1 行だけなら揃える相手がいないので、行頭の空白も落とす
    public static func sanitizedText(_ text: String) -> String {
        let trimmed = trimmingBlankLines(textLines(text).map(trimmingTrailingWhitespace))
        // 上限で切った結果、末尾に空行が残ることがあるので、もう一度落とす。
        // 1 行だけかどうかは切ったあとで決める（先に決めると、整え直したときに結果が変わる）
        let limited = trimmingBlankLines(Array(trimmed.prefix(maxTextLines)))
        guard limited.count > 1 else { return clippedLine(trimmingWhitespace(limited.first ?? "")) }
        let clipped = trimmingBlankLines(limited.map(clippedLine))
        guard clipped.count > 1 else { return trimmingWhitespace(clipped.first ?? "") }
        return clipped.joined(separator: "\n")
    }

    /// 1 行を文字数の上限で切る。切った結果、終わりに残った空白も落とす
    private static func clippedLine(_ line: String) -> String {
        trimmingTrailingWhitespace(String(line.prefix(maxTextLength)))
    }

    private static func trimmingWhitespace(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }

    private static func trimmingTrailingWhitespace(_ line: String) -> String {
        guard let last = line.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(line[...last])
    }

    /// 前後の空行を落とす。途中の空行は残す
    private static func trimmingBlankLines(_ lines: [String]) -> [String] {
        guard let first = lines.firstIndex(where: { !$0.isEmpty }),
              let last = lines.lastIndex(where: { !$0.isEmpty })
        else { return [] }
        return Array(lines[first...last])
    }
}
