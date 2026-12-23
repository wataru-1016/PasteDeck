import SwiftUI

// パレットの大きさ（設定の「パレットの大きさ」）を、文字と余白へ実寸で反映するための部品。
// `scaleEffect` や NSView の座標の拡大で中身ごと引き伸ばすと、SwiftUI の文字は元の解像度の
// まま拡大されてにじむ（等倍のディスプレイで目立つ）。そのため、寸法のほうに倍率を掛ける

private struct PaletteScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// 文字・余白・部品の寸法に掛ける倍率。コマンドパレットの中だけで設定する。
    /// 下端バーと設定画面では 1 のままなので、共有の部品は従来の大きさになる
    var paletteScale: CGFloat {
        get { self[PaletteScaleKey.self] }
        set { self[PaletteScaleKey.self] = newValue }
    }
}

extension Font {
    /// macOS の `.caption` と `.caption2` の大きさ。どちらも 10pt で太さも同じ
    private static let captionSize: CGFloat = 10

    static func caption(scale: CGFloat) -> Font {
        scale == 1 ? .caption : .system(size: captionSize * scale)
    }

    static func caption2(scale: CGFloat) -> Font {
        scale == 1 ? .caption2 : .system(size: captionSize * scale)
    }
}

extension View {
    /// 枠付きのボタンの大きさを倍率に合わせる。ボタンの高さは段（`ControlSize`）でしか
    /// 変えられないため、段を上げたうえで文字の大きさを倍率どおりにする
    @ViewBuilder
    func scaledControl(_ size: ControlSize = .regular, scale: CGFloat) -> some View {
        if scale == 1 {
            controlSize(size)
        } else {
            controlSize(size.raised(for: scale))
                .font(.system(size: size.labelFontSize * scale))
        }
    }
}

private extension ControlSize {
    private static let ascending: [ControlSize] = [.mini, .small, .regular, .large, .extraLarge]

    /// 標準の倍率でのボタンの文字の大きさ
    var labelFontSize: CGFloat {
        switch self {
        case .mini: return 9
        case .small: return 11
        default: return 13
        }
    }

    func raised(for scale: CGFloat) -> ControlSize {
        let steps = scale < 1.2 ? 0 : (scale < 1.6 ? 1 : 2)
        guard let index = Self.ascending.firstIndex(of: self) else { return self }
        return Self.ascending[min(index + steps, Self.ascending.count - 1)]
    }
}
