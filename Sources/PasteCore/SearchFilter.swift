import Foundation

/// 履歴の絞り込み（インクリメンタル検索・ピン留めフィルター・種別フィルター）
public enum SearchFilter {
    public static func apply(
        _ items: [ClipboardItem],
        query: String,
        pinnedOnly: Bool,
        kind: ItemKind? = nil
    ) -> [ClipboardItem] {
        var base = pinnedOnly ? items.filter(\.isPinned) : items
        if let kind {
            base = base.filter { $0.kind == kind }
        }
        let tokens = SearchText.normalized(query)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return base }
        return base.filter { item in
            let haystack = haystack(for: item)
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    /// 種別フィルターの切り替え順: すべて (nil) → テキスト → リンク → 画像 → ファイル → すべて (nil)
    public static func nextKind(after current: ItemKind?, reverse: Bool = false) -> ItemKind? {
        let cycle: [ItemKind?] = [nil] + ItemKind.allCases.map { Optional($0) }
        guard let index = cycle.firstIndex(of: current) else { return nil }
        let step = reverse ? -1 : 1
        let nextIndex = (index + step + cycle.count) % cycle.count
        return cycle[nextIndex]
    }

    static func haystack(for item: ClipboardItem) -> String {
        // preview は先頭 400 文字で切れているため、その先を持っているものはそちらを見る。
        // 長いメール本文の後半にある語で探せないと「あの文どこだっけ」に応えられない
        var parts = [item.searchText ?? item.preview]
        if let ocrText = item.ocrText, !ocrText.isEmpty {
            parts.append(ocrText)
        }
        if let appName = item.sourceAppName {
            parts.append(appName)
        }
        if let urls = item.fileURLs {
            parts.append(contentsOf: urls.compactMap { URL(string: $0)?.lastPathComponent })
        }
        // 部品ごとに正規化すると同じ処理を何度も走らせることになるため、繋いでから一度だけ掛ける
        return SearchText.normalized(parts.joined(separator: "\n"))
    }
}
