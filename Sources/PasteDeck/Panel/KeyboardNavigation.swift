import AppKit

/// システム設定の「キーボード」>「キーボードナビゲーション」に合わせた、Tab の使い分け。
///
/// オフ（初期値）のときは Tab でボタンへ移れないため、Tab を種別の切り替えに使う。
/// オンのときは Tab をボタンへの移動に使い、種別の切り替えは ⌃Tab で行う（⌃Tab はオフでも効く）
enum KeyboardNavigation {
    static var isEnabled: Bool { NSApp.isFullKeyboardAccessEnabled }

    /// 種別を切り替えるキーの表記
    static var kindFilterKey: String { isEnabled ? "⌃Tab" : "Tab" }
    static var reverseKindFilterKey: String { isEnabled ? "⌃⇧Tab" : "⇧Tab" }
}
