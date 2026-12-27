import Foundation
import PasteCore

/// 複数選択した項目を 1 つにまとめた中身。
/// 貼り付け・コピー・ドラッグのどれで渡しても同じ結果になるよう、作り方をここにそろえる
enum MultiItemContent {
    /// テキストとリンクを、渡した順に改行でつなぐ
    static func joinedText(of items: [ClipboardItem], store: HistoryStore) -> String {
        MultiPasteRules.joinTexts(items.map { item in
            store.flavors(for: item.id)?[CaptureRules.plainTextType]
                .flatMap { String(data: $0, encoding: .utf8) } ?? item.preview
        })
    }

    /// 画像とファイルを、渡した順のファイル一覧にする。画像は PNG に書き出す。
    /// 元ファイルが無くなったものと、重複したものは除く
    static func fileURLs(of items: [ClipboardItem], store: HistoryStore) -> [URL] {
        let urls = items.flatMap { item -> [URL] in
            if item.kind == .fileList {
                return FileLinkRules.existing((item.fileURLs ?? []).compactMap { URL(string: $0) })
            }
            guard let png = store.flavors(for: item.id)?[CaptureRules.pngType],
                  let url = ImageFileExporter.write(png: png, item: item)
            else { return [] }
            return [url]
        }
        return MultiPasteRules.deduplicatedURLStrings(urls.map(\.absoluteString)).compactMap(URL.init(string:))
    }
}
