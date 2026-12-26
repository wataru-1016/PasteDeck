import Foundation

/// sRGB の色。0〜1 で持つ
public struct ReadableRGB: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public static let white = ReadableRGB(red: 1, green: 1, blue: 1)
    public static let black = ReadableRGB(red: 0, green: 0, blue: 0)

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// 0xRRGGBB から作る
    public init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// WCAG 2 の相対輝度
    public var relativeLuminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 のコントラスト比（1〜21）
    public func contrast(with other: ReadableRGB) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    func mixed(with other: ReadableRGB, amount: Double) -> ReadableRGB {
        ReadableRGB(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount
        )
    }
}

/// 利用者が選ぶアクセントカラーのように、前もって濃さを確かめられない色を読める濃さへ直す規則
public enum ReadableColorRules {
    private static let steps = 50

    /// `opponent`（文字なら地、塗りなら上に載せる文字）との比が `minimumRatio` に届くまで、
    /// 色味を残したまま、明るい相手には黒を、暗い相手には白を混ぜる。届いていればそのまま返す
    public static func adjusted(
        _ color: ReadableRGB,
        against opponent: ReadableRGB,
        minimumRatio: Double
    ) -> ReadableRGB {
        let target: ReadableRGB = opponent.contrast(with: .black) >= opponent.contrast(with: .white) ? .black : .white
        for step in 0...steps {
            let candidate = color.mixed(with: target, amount: Double(step) / Double(steps))
            if candidate.contrast(with: opponent) >= minimumRatio { return candidate }
        }
        return target
    }
}
