import SwiftUI

/// キーの表示。見た目は 2 通りある。
///
/// - 枠あり（既定）: キーボードのキートップに寄せたチップ。ショートカット設定の現在値表示で使う
/// - 枠なし: 薄い等幅の文字だけ。パネルの中で使う。パネルでは地と枠のあるものを「押せるもの」
///   だけにそろえ、押せないキーの表示がボタンより目立たないようにする
struct KeycapView: View {
    let key: String
    var fontSize: Double = 12
    /// `⌘⌫` のような 2 文字のキーと `↩` のような 1 文字のキーで大きさが揃うようにする下限幅（枠ありのときだけ）
    var minWidth: Double = 27
    /// 枠と地を付けるか
    var isFramed = true
    /// 文字の色を外から決めるとき（色の付いたチップの中に置くときなど）
    var color: Color?

    /// パレットの中とガラスの土台の上では、地に対して比を確かめた色に替える（カードと設定画面は従来どおり）
    @Environment(\.paletteColors) private var palette
    /// パレットの大きさの倍率。渡された `fontSize` に掛ける（パレットの外では 1）
    @Environment(\.paletteScale) private var scale

    private var scaledFontSize: Double { fontSize * scale }

    var body: some View {
        if isFramed {
            framed
        } else {
            Text(key)
                .font(.system(size: scaledFontSize, weight: .medium, design: .monospaced))
                .foregroundStyle(color.map { AnyShapeStyle($0) }
                                 ?? paletteStyle(palette?.secondaryText, else: Color.readableSecondary))
        }
    }

    private var framed: some View {
        let shape = RoundedRectangle(cornerRadius: scaledFontSize * 0.42, style: .continuous)
        return Text(key)
            .font(.system(size: scaledFontSize, weight: .semibold))
            .foregroundStyle(paletteStyle(palette?.primaryText, else: .primary.opacity(0.8)))
            .padding(.horizontal, scaledFontSize * 0.58)
            .padding(.vertical, scaledFontSize * 0.25)
            .frame(minWidth: minWidth * scale)
            .background(shape.fill(palette?.keycapFill ?? Color.primary.opacity(0.09)))
            .overlay(shape.stroke(palette?.keycapStroke ?? Color.primary.opacity(0.14), lineWidth: 1))
    }
}
