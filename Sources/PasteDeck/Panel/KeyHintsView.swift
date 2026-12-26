import PasteCore
import SwiftUI

/// パネル下端に並ぶキーボードショートカットの一覧。
///
/// ここに並ぶものは押せない案内なので、ボタンに見えないよう地も枠も付けない。
/// 「説明 キー」の順に並べ、説明を主（濃い文字）、キーを従（薄い等幅の文字）にする。
/// 役割の近いものを組にまとめ、組の間は縦線で区切る
struct KeyHintsView: View {
    /// ⇧↩ の意味は選んでいるアイテムで変わるため、外から受け取る
    let alternatePaste: AlternatePaste
    /// 選択を動かす矢印と Space の役割は表示スタイルで変わるため、外から受け取る
    let style: PanelStyle
    /// 削除を ⌘Z で戻せるか。戻せる間だけ案内を足す
    let canUndoDelete: Bool
    /// 選択中の項目で編集（⌘E）と文字の読み取り（⌘R）が使えるか。使えないキーは案内しない
    let canEdit: Bool
    let canRecognizeText: Bool

    @Environment(\.paletteColors) private var palette
    @Environment(\.paletteScale) private var scale

    private static let keyFontSize: Double = 11
    private static let labelFontSize: Double = 12
    /// 「説明＋キー」の組どうしの間隔。組の内側（`itemSpacing`）より広く取って、
    /// どのキーがどの動作に対応しているかが間隔だけで読み取れるようにする
    private static let hintSpacing: Double = 14
    private static let itemSpacing: Double = 5
    /// 役割の組を区切る縦線と、その左右の余白
    private static let separatorHeight: Double = 12
    private static let separatorPadding: Double = 2

    private struct KeyHint: Identifiable {
        let key: String
        let label: String

        var id: String { key }
    }

    /// キーと動作の対応を、役割の近いものどうしの組にしたもの。
    /// `PanelController.handleKey(_:)` の分岐と一致させる。
    ///
    /// コマンドパレットは幅（840pt）に 1 行で収めるため、無くても困らない案内を省く。
    /// - 番号で貼り付け: 各行の左端に ⌘1〜⌘9 が出ている
    /// - コピーの別のキー（⌥↩）: ⌘C だけを案内する
    /// - 閉じる: esc で閉じるのは macOS の慣例どおり
    /// 省いた案内のキーも、操作そのものは効く
    private var groups: [[KeyHint]] {
        let isCondensed = style.isFloatingDialog
        var pasteGroup = [
            KeyHint(key: "↩", label: "貼り付け"),
            KeyHint(key: "⇧↩", label: Self.label(for: alternatePaste)),
        ]
        if !isCondensed {
            pasteGroup.append(KeyHint(key: "⌘1〜9", label: "番号で貼り付け"))
        }
        pasteGroup.append(KeyHint(key: isCondensed ? "⌘C" : "⌘C / ⌥↩", label: "コピー"))

        // 選んだ項目で出入りする案内は組の後ろに置き、ピンと削除の位置がずれないようにする
        var itemGroup = [
            KeyHint(key: "⌘P", label: "ピン"),
            KeyHint(key: "⌘⌫", label: "削除"),
        ]
        if canUndoDelete { itemGroup.append(KeyHint(key: "⌘Z", label: "元に戻す")) }
        if canEdit { itemGroup.append(KeyHint(key: "⌘E", label: "編集")) }
        if canRecognizeText { itemGroup.append(KeyHint(key: "⌘R", label: "文字を読む")) }

        var result = [
            // 見る・選ぶ
            [
                KeyHint(key: style.moveKeysLabel, label: "選択"),
                KeyHint(key: "Space", label: Self.previewLabel(for: style)),
                KeyHint(key: "⌘D", label: "複数選択"),
            ],
            // 貼る・コピーする
            pasteGroup,
            // 項目を変える
            itemGroup,
        ]
        if !isCondensed {
            result.append([KeyHint(key: "esc", label: "閉じる")])
        }
        return result
    }

    /// どちらも 4 文字に揃える。長さが変わると、カードを選び直すたびに
    /// 右端の一覧全体が横にずれて目障りになる
    private static func label(for alternatePaste: AlternatePaste) -> String {
        switch alternatePaste {
        case .plainText: return "プレーン"
        case .file: return "ファイル"
        }
    }

    /// 右ペインで常に概要を見せているスタイルでは、Space はそれを広げる「拡大」になる。
    /// 右ペインの無いスタイル（下端バー・コンパクトパレット）では、そのまま「プレビュー」
    private static func previewLabel(for style: PanelStyle) -> String {
        style.showsPreviewPane ? "拡大" : "プレビュー"
    }

    var body: some View {
        // どのスタイルでも 1 行に並べる。段を分けると、案内の続きを探して視線が上下する
        hintRow(groups)
            .lineLimit(1)
            // 検索フィールドが固定幅のため、余白の取り合いで潰れないよう理想サイズを保つ
            .fixedSize()
    }

    private func hintRow(_ rowGroups: [[KeyHint]]) -> some View {
        HStack(spacing: Self.hintSpacing * scale) {
            ForEach(Array(rowGroups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    separator
                }
                ForEach(group) { hint in
                    HStack(alignment: .firstTextBaseline, spacing: Self.itemSpacing * scale) {
                        Text(hint.label)
                            .font(.system(size: Self.labelFontSize * scale))
                            .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary.opacity(0.85)))
                        KeycapView(key: hint.key, fontSize: Self.keyFontSize, isFramed: false)
                    }
                    // 読み上げでは「貼り付け、↩」のように 1 つの案内として読ませる
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(palette?.separator ?? Color.primary.opacity(0.15))
            .frame(width: 1, height: Self.separatorHeight * scale)
            .padding(.horizontal, Self.separatorPadding * scale)
            .accessibilityHidden(true)
    }
}
