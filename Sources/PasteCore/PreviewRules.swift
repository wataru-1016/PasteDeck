import CoreGraphics
import Foundation

/// パネルの高さモード
public enum PanelHeightMode: Equatable, Sendable {
    case compact
    case preview
    /// ⌘E のテキスト編集中。下端バーと通常のコマンドパレットでは大きさを変えないが、
    /// コンパクトパレットは小さすぎて編集欄が収まらないため、この間だけ広げる
    case textEditing
    /// ⌘E の画像編集中。画像のピクセル数に合わせて大きさを変える。
    /// 読み込みが終わるまでと、読み込めなかったときは nil
    case imageEditing(imageSize: CGSize?)
}

/// クイックプレビューと空状態表示の判定ロジック（純粋関数のみ・テスト対象）
public enum PreviewRules {
    /// プレビューに一度に描画する本文の文字数上限
    public static let maxTextLength = 50_000

    /// プレビュー用に本文を切り詰める。上限以下ならそのまま返す
    public static func displayText(_ fullText: String) -> (text: String, isTruncated: Bool) {
        guard fullText.count > maxTextLength else {
            return (fullText, false)
        }
        return (String(fullText.prefix(maxTextLength)), true)
    }

    /// 検索欄が空で、表示中のアイテムがあるときだけ Space でプレビューを開ける
    public static func canOpenPreviewWithSpace(query: String, hasItems: Bool) -> Bool {
        query.isEmpty && hasItems
    }

    /// 絞り込み条件に応じた空状態のメッセージ
    public static func emptyStateMessage(
        query: String,
        pinnedOnly: Bool,
        kind: ItemKind?,
        isTemporaryMode: Bool = false
    ) -> (title: String, subtitle: String?) {
        if !query.isEmpty {
            let subtitle = (pinnedOnly || kind != nil)
                ? "絞り込み条件を外すと他の履歴が見つかることがあります"
                : nil
            return ("「\(query)」に一致する履歴はありません", subtitle)
        }

        switch (pinnedOnly, kind) {
        case (false, nil):
            if isTemporaryMode {
                return ("シークレットモードです", "コピーした内容はメモリ上だけに残ります（終了時に破棄）")
            }
            return ("コピーした内容がここに並びます", "テキスト・リンク・画像・ファイルに対応しています")
        case (true, nil):
            return ("ピン留めした項目はまだありません", nil)
        case (false, let kind?):
            return ("\(kindLabel(kind))の履歴はまだありません", nil)
        case (true, let kind?):
            return ("ピン留めした\(kindLabel(kind))の履歴はありません", nil)
        }
    }

    private static func kindLabel(_ kind: ItemKind) -> String {
        switch kind {
        case .text: return "テキスト"
        case .link: return "リンク"
        case .image: return "画像"
        case .fileList: return "ファイル"
        }
    }
}
