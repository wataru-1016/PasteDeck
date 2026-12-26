import AppKit
import SwiftUI

/// システム設定の「アクセシビリティ」>「ディスプレイ」に合わせるための判定。
///
/// パネルの大きさを変えるのは AppKit、中身を描くのは SwiftUI なので、両方から同じ値を読めるよう
/// `NSWorkspace` に尋ねる。値はパネルを開くたびに描き直すときに読まれる
enum DisplayAccessibility {
    /// 「視差効果を減らす」がオンか
    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 「コントラストを上げる」がオンか
    static var increasesContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// 位置や大きさが動くアニメーション。「視差効果を減らす」がオンなら nil（すぐに切り替える）
    static func motion(_ animation: Animation) -> Animation? {
        reducesMotion ? nil : animation
    }

    /// 枠線の濃さ。「コントラストを上げる」がオンなら、面の境目がはっきり分かる濃さにする
    static func outlineOpacity(_ standard: Double) -> Double {
        increasesContrast ? max(standard, 0.55) : standard
    }
}
