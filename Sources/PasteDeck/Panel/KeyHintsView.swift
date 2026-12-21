import PasteCore
import SwiftUI

/// パネル下端に並ぶキーボードショートカットの一覧。
///
/// キーと説明を 1 本のテキストで繋げると `⇧↩ プレーン ⌘P ピン` のように記号と語が
/// 地続きになって読み取りづらいため、キーだけキーキャップ風のチップに分けている。
struct KeyHintsView: View {
    /// ⇧↩ の意味は選んでいるアイテムで変わるため、外から受け取る
    let alternatePaste: AlternatePaste
    /// 選択を動かす矢印と Space の役割は表示スタイルで変わるため、外から受け取る
    let style: PanelStyle

    @Environment(\.paletteColors) private var palette

    private static let keyFontSize: Double = 12
    private static let labelFontSize: Double = 12
    /// 「キー＋説明」の組どうしの間隔。組の内側（`itemSpacing`）より広く取って、
    /// どのキーがどの動作に対応しているかが間隔だけで読み取れるようにする
    private static let groupSpacing: Double = 16
    private static let itemSpacing: Double = 6
    /// コマンドパレットで 2 段に折り返したときの段の間隔
    private static let rowSpacing: Double = 6

    private struct KeyHint: Identifiable {
        let key: String
        let label: String

        var id: String { key }
    }

    /// キーと動作の対応。`PanelController.handleKey(_:)` の分岐と一致させる
    private var hints: [KeyHint] {
        [
            KeyHint(key: style.moveKeysLabel, label: "選択"),
            KeyHint(key: "↩", label: "貼り付け"),
            KeyHint(key: "⇧↩", label: Self.label(for: alternatePaste)),
            KeyHint(key: "⌘C / ⌥↩", label: "コピー"),
            KeyHint(key: "⌘D", label: "複数選択"),
            KeyHint(key: "Space", label: Self.previewLabel(for: style)),
            KeyHint(key: "⌘1〜9", label: "番号で貼り付け"),
            KeyHint(key: "⌘E", label: "編集"),
            KeyHint(key: "⌘R", label: "文字を読む"),
            KeyHint(key: "⌘P", label: "ピン"),
            KeyHint(key: "⌘⌫", label: "削除"),
            KeyHint(key: "esc", label: "閉じる"),
        ]
    }

    /// どちらも 4 文字に揃える。長さが変わると、カードを選び直すたびに
    /// 右端の一覧全体が横にずれて目障りになる
    private static func label(for alternatePaste: AlternatePaste) -> String {
        switch alternatePaste {
        case .plainText: return "プレーン"
        case .file: return "ファイル"
        }
    }

    /// コマンドパレットは右ペインで常に概要を見せているため、Space は「拡大」になる
    private static func previewLabel(for style: PanelStyle) -> String {
        switch style {
        case .bottomBar: return "プレビュー"
        case .commandPalette: return "拡大"
        }
    }

    var body: some View {
        Group {
            switch style {
            case .bottomBar:
                hintRow(hints)
            case .commandPalette:
                // パレットの幅（840pt）では 1 行に並べると後ろの組が見切れ、
                // スクロールの目印も出ないため続きに気づけない。半分ずつ 2 段に折り返す
                let half = (hints.count + 1) / 2
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    hintRow(Array(hints.prefix(half)))
                    hintRow(Array(hints.dropFirst(half)))
                }
            }
        }
        .lineLimit(1)
        // 検索フィールドが固定幅のため、余白の取り合いで潰れないよう理想サイズを保つ
        .fixedSize()
    }

    private func hintRow(_ rowHints: [KeyHint]) -> some View {
        HStack(spacing: Self.groupSpacing) {
            ForEach(rowHints) { hint in
                HStack(spacing: Self.itemSpacing) {
                    KeycapView(key: hint.key, fontSize: Self.keyFontSize)
                    Text(hint.label)
                        .font(.system(size: Self.labelFontSize))
                        .foregroundStyle(paletteStyle(palette?.secondaryText, else: .secondary))
                }
            }
        }
    }
}
