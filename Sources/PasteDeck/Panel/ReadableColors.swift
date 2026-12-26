import PasteCore
import SwiftUI

// パレットの配色（`PaletteColors`）が渡らない面（カード・編集画面・拡大プレビュー）で使う文字の色。
//
// システムの `.secondary` と `.tertiary` は、ライトの不透明の面で 4.0:1 と 1.9:1 しかなく、
// 小さな文字に要る 4.5:1 に届かない

extension Color {
    /// 補助の文字の色。ウィンドウの地の上で、ライト 5.6:1・ダーク 6.6:1
    /// （「コントラストを上げる」がオンのときは 9:1 以上）
    static var readableSecondary: Color {
        Color.primary.opacity(DisplayAccessibility.increasesContrast ? 0.88 : 0.7)
    }
}

extension ItemKind {
    /// 種別の色で文字を書くときの色。`tint` はアイコンや塗り向けで、小さな文字には薄い
    func textTint(in scheme: ColorScheme) -> Color {
        PaletteColors.resolve(scheme).tint(for: self)
    }
}

/// 注意の一文。色はアイコンだけに付け、文字は本文の色にする
/// （オレンジや赤の小さな文字は、ライトの地で 4.5:1 に届かない）
struct WarningLabel: View {
    let text: String
    var tint: Color = .orange

    var body: some View {
        Label {
            Text(text).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(tint)
        }
    }
}
