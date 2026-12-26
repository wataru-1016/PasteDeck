import AppKit
import PasteCore
import SwiftUI

/// コマンドパレットの配色。ライト / ダークはシステムの外観に従う。
///
/// パレットは画面の中ほどに浮くため、地の面が透けていると背後のウィンドウや壁紙の
/// 明るさで文字が埋もれる。地はほぼ不透明にし、前景色はその地に対して比を確かめた値を
/// 名前を付けてここに集める（濃さを調整するときはこのファイルだけを触る）。
/// macOS 26 以降は窓の土台がガラスになるため、この地は履歴と内容を載せる面に使う。
/// ガラスに直接載る上部とキーヒントには `onGlass` を使う。
///
/// コントラスト比は、地の面（`background` を `backgroundOpacity` で重ねたもの）の背後が
/// 真っ黒・真っ白のどちらでも下回らない最小値。WCAG 2 の相対輝度で計算した。
/// 目安は本文 12:1 以上、補助の文字・ラベル・アイコン 4.5:1 以上
/// - ライト: 本文 14.2、補助 6.2、青 5.8 / 紫 6.8 / 橙 5.7 / 緑 6.0、
///   選択チップの白文字 6.8〜8.1、種別の札 4.8〜5.6、キー表示 16.3
/// - ダーク: 本文 15.3、補助 6.9、青 6.6 / 紫 6.9 / 橙 8.3 / 緑 8.0、
///   選択チップの濃い文字 7.4〜9.2、種別の札 4.9〜5.9、キー表示 11.2
///
/// アクセント（選択中の行・選択中のチップ・ピン）は、システム設定のアクセントカラーから作る。
/// 黄や緑はそのままでは読めないため、`ReadableColorRules` で 4.5:1 に届く濃さへ直す。
/// 「コントラストを上げる」がオンのときは 7:1 を目安にし、枠線も濃くする
///
/// 下端バーは、ガラスの土台のときだけ、ガラスに載る部分と帯にこの配色を使う。カードと、
/// macOS 26 より前の下端バーには使わない（`paletteColors` が nil のときは従来の色のまま）
struct PaletteColors {
    /// ガラスの土台に、地の色を重ねる濃さ。ガラス自体の明るさの調整を含めない単純な重ね合わせの計算で、
    /// 背後が真っ黒・真っ白でも本文の色が 4.5:1 を下回らない（ライト 5.8・ダーク 4.7）。
    /// 補助の文字の色は 2.1:1 まで落ちるため、ガラスの上では使わない（`onGlass`）
    static var glassTintOpacity: Double { DisplayAccessibility.increasesContrast ? 0.92 : 0.62 }

    /// 文字とアイコンに要る比。後ろは「コントラストを上げる」がオンのとき
    private static let minimumRatio: Double = 4.5
    private static let increasedMinimumRatio: Double = 7

    /// 選択中の行に敷くアクセントの色の濃さ。システムのどのアクセントカラーでも、行の上の
    /// 補助の文字と種別の色が 4.5:1 を下回らない上限に近い値（最小 4.7。左端の線は 3.4）
    private static let selectedRowFillOpacity: Double = 0.14

    /// 地の面の色と不透明度。下にぼかし（material）を敷いたうえで重ねる
    let background: Color
    private(set) var backgroundOpacity: Double
    /// 本文（行の要約・検索欄の文字・右ペインの本文）
    private(set) var primaryText: Color
    /// 補助の文字・ラベル・アイコン（アプリ名・時刻・件数・未選択のチップ・キーヒントの説明）
    private(set) var secondaryText: Color
    /// 色の面（選択中のチップ・複数選択の番号）の上に載せる文字
    let onTintText: Color
    /// 区切り線とダイアログの外枠
    private(set) var separator: Color
    private(set) var frameStroke: Color
    /// チップや札など控えめな操作部品の面と枠
    private(set) var controlFill: Color
    private(set) var controlStroke: Color
    /// 検索欄の面と枠。ライトは地より明るく、ダークは地より暗くして浮かせる
    let searchFill: Color
    private(set) var searchStroke: Color
    /// 選択中の行の面。アクセントの色を薄く敷く。濃く塗ると種別の色分けと補助の文字が
    /// 読みにくくなるため、選択は行の左端の線（`accent`）と合わせて示す
    private(set) var selectedRowFill: Color
    /// ポインタを合わせた行の面。地よりわずかに濃く（ダークは明るく）する
    private(set) var hoverRowFill: Color
    /// 右ペインの本文を囲むカードの面と枠
    let cardFill: Color
    private(set) var cardStroke: Color
    /// キー表示（⌘1・Tab・⇧⌘P・下部のキーヒント）の面と枠
    let keycapFill: Color
    let keycapStroke: Color
    /// アクセント（選択中のチップ・ピン・アイコン）。利用者のアクセント色を、
    /// 地に対して読める濃さに直したもの
    private(set) var accent: Color
    /// 種別ごとの色（テキスト・リンク・画像・ファイル）。システムの色は明るい地で薄すぎ、
    /// 暗い地で濃すぎるため、外観ごとに比を確かめた値を持つ
    private(set) var textTint: Color
    private(set) var linkTint: Color
    private(set) var imageTint: Color
    private(set) var fileTint: Color
    /// 種別の札の下地。札の文字は種別の色、下地はその色をこの不透明度で敷く
    let kindBadgeFillOpacity: Double
    /// シークレットモードの帯と、複数選択の帯
    private(set) var temporaryModeText: Color
    let temporaryModeFill: Color
    private(set) var selectionBarFill: Color

    func tint(for kind: ItemKind) -> Color {
        switch kind {
        case .text: return textTint
        case .link: return linkTint
        case .image: return imageTint
        case .fileList: return fileTint
        }
    }

    /// ガラスの上に直接載せる部品（上部とキーヒント）の配色。
    /// 補助の文字も本文の色にして、背後が透けても読めるようにする
    var onGlass: PaletteColors {
        var colors = self
        colors.secondaryText = primaryText
        return colors
    }

    /// 同じ条件の配色を何度も計算しないための控え。メインスレッドからだけ使う
    private struct CacheKey: Hashable {
        let isDark: Bool
        let accent: ReadableRGB
        let increasesContrast: Bool
    }
    private static var cache: [CacheKey: PaletteColors] = [:]

    /// 外観・アクセントカラー・「コントラストを上げる」に合わせた配色
    static func resolve(_ scheme: ColorScheme) -> PaletteColors {
        let key = CacheKey(
            isDark: scheme == .dark,
            accent: systemAccent(isDark: scheme == .dark),
            increasesContrast: DisplayAccessibility.increasesContrast
        )
        if let cached = cache[key] { return cached }
        let base = key.isDark ? dark : light
        let contrasted = key.increasesContrast ? base.withIncreasedContrast(isDark: key.isDark) : base
        let resolved = contrasted.withAccent(key)
        cache[key] = resolved
        return resolved
    }

    private static func systemAccent(isDark: Bool) -> ReadableRGB {
        var accent = ReadableRGB(hex: 0x007AFF)
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
            accent = ReadableRGB(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        }
        return accent
    }

    private static func backgroundRGB(isDark: Bool) -> ReadableRGB {
        ReadableRGB(hex: isDark ? 0x1C1C1E : 0xF5F5F7)
    }

    private func withAccent(_ key: CacheKey) -> PaletteColors {
        let ratio = key.increasesContrast ? Self.increasedMinimumRatio : Self.minimumRatio
        var colors = self
        colors.accent = Self.color(ReadableColorRules.adjusted(
            key.accent, against: Self.backgroundRGB(isDark: key.isDark), minimumRatio: ratio
        ))
        colors.selectedRowFill = colors.accent.opacity(Self.selectedRowFillOpacity)
        colors.selectionBarFill = colors.accent.opacity(key.isDark ? 0.14 : 0.10)
        return colors
    }

    /// 「コントラストを上げる」がオンのときの配色。文字と種別の色を濃くし、地を透かさず、枠線を濃くする
    private func withIncreasedContrast(isDark: Bool) -> PaletteColors {
        let line = isDark ? Color.white : Color.black
        func tint(light: UInt32, dark: UInt32) -> Color {
            Self.color(ReadableColorRules.adjusted(
                ReadableRGB(hex: isDark ? dark : light),
                against: Self.backgroundRGB(isDark: isDark),
                minimumRatio: Self.increasedMinimumRatio
            ))
        }
        var colors = self
        colors.backgroundOpacity = 1
        colors.primaryText = line
        colors.secondaryText = Self.rgb(isDark ? 0xE2E2E8 : 0x2E2E33)
        colors.separator = line.opacity(0.55)
        colors.frameStroke = line.opacity(0.55)
        colors.controlFill = line.opacity(isDark ? 0.16 : 0.10)
        colors.controlStroke = line.opacity(0.55)
        colors.searchStroke = line.opacity(0.6)
        colors.hoverRowFill = line.opacity(0.12)
        colors.cardStroke = line.opacity(0.55)
        colors.textTint = tint(light: 0x0A56B8, dark: 0x5DB0FF)
        colors.linkTint = tint(light: 0x7027B0, dark: 0xC49BFF)
        colors.imageTint = tint(light: 0x964200, dark: 0xFFAE4A)
        colors.fileTint = tint(light: 0x17652B, dark: 0x5CD27A)
        colors.temporaryModeText = tint(light: 0x6A23A8, dark: 0xCDA6FF)
        return colors
    }

    /// ライト: Paco と同じく明るい地に濃い文字
    private static let light = PaletteColors(
        background: rgb(0xF5F5F7),
        backgroundOpacity: 0.96,
        primaryText: rgb(0x1D1D1F),
        secondaryText: rgb(0x55555C),
        onTintText: .white,
        separator: Color.black.opacity(0.15),
        frameStroke: Color.black.opacity(0.12),
        controlFill: Color.black.opacity(0.05),
        controlStroke: Color.black.opacity(0.14),
        searchFill: Color.white.opacity(0.85),
        searchStroke: Color.black.opacity(0.16),
        selectedRowFill: rgb(0x0A56B8).opacity(selectedRowFillOpacity),
        hoverRowFill: Color.black.opacity(0.035),
        cardFill: Color.white.opacity(0.70),
        cardStroke: Color.black.opacity(0.12),
        keycapFill: Color.white.opacity(0.80),
        keycapStroke: Color.black.opacity(0.25),
        accent: rgb(0x0A56B8),
        textTint: rgb(0x0A56B8),
        linkTint: rgb(0x7027B0),
        imageTint: rgb(0x964200),
        fileTint: rgb(0x17652B),
        kindBadgeFillOpacity: 0.12,
        temporaryModeText: rgb(0x6A23A8),
        temporaryModeFill: rgb(0x6A23A8).opacity(0.10),
        selectionBarFill: rgb(0x0A56B8).opacity(0.10)
    )

    /// ダーク: ライトの反転。ほぼ不透明の濃い地に明るい文字
    private static let dark = PaletteColors(
        background: rgb(0x1C1C1E),
        backgroundOpacity: 0.96,
        primaryText: .white,
        secondaryText: rgb(0xADADB5),
        onTintText: rgb(0x1C1C1E),
        separator: Color.white.opacity(0.16),
        frameStroke: Color.white.opacity(0.16),
        controlFill: Color.white.opacity(0.07),
        controlStroke: Color.white.opacity(0.16),
        searchFill: Color.black.opacity(0.30),
        searchStroke: Color.white.opacity(0.20),
        selectedRowFill: rgb(0x5DB0FF).opacity(selectedRowFillOpacity),
        hoverRowFill: Color.white.opacity(0.04),
        cardFill: Color.black.opacity(0.18),
        cardStroke: Color.white.opacity(0.12),
        keycapFill: Color.white.opacity(0.10),
        keycapStroke: Color.white.opacity(0.28),
        accent: rgb(0x5DB0FF),
        textTint: rgb(0x5DB0FF),
        linkTint: rgb(0xC49BFF),
        imageTint: rgb(0xFFAE4A),
        fileTint: rgb(0x5CD27A),
        kindBadgeFillOpacity: 0.16,
        temporaryModeText: rgb(0xCDA6FF),
        temporaryModeFill: rgb(0xCDA6FF).opacity(0.14),
        selectionBarFill: rgb(0x5DB0FF).opacity(0.14)
    )

    /// 0xRRGGBB を sRGB の色にする
    private static func rgb(_ hex: UInt32) -> Color {
        color(ReadableRGB(hex: hex))
    }

    private static func color(_ value: ReadableRGB) -> Color {
        Color(.sRGB, red: value.red, green: value.green, blue: value.blue)
    }
}

private struct PaletteColorsKey: EnvironmentKey {
    static let defaultValue: PaletteColors? = nil
}

extension EnvironmentValues {
    /// パレットの中と、ガラスの土台に載る下端バーの部品にだけ設定する。nil のとき
    /// （カードや、パネルに重ねる編集画面・拡大プレビュー）は、各部品が従来の色を使う
    var paletteColors: PaletteColors? {
        get { self[PaletteColorsKey.self] }
        set { self[PaletteColorsKey.self] = newValue }
    }
}

/// パレットの色があればそれを、無ければ従来の書き方（`.secondary` など）を使う。
/// `Color` と階層のスタイルは型が違い `??` で並べられないため、ここで包む
func paletteStyle<S: ShapeStyle>(_ color: Color?, else fallback: S) -> AnyShapeStyle {
    if let color { return AnyShapeStyle(color) }
    return AnyShapeStyle(fallback)
}
