import Foundation

/// 履歴パネルの表示スタイル
enum PanelStyle: String, CaseIterable {
    /// 画面下端からスライドする横スクロールのカード列（従来の表示）
    case bottomBar
    /// 画面中央やや上に浮かぶ、縦リストと右プレビューのダイアログ
    case commandPalette

    /// メニューに出す名前
    var title: String {
        switch self {
        case .bottomBar: return "下端バー"
        case .commandPalette: return "コマンドパレット"
        }
    }

    /// 選択を動かすキーの表記。`PanelController` のキー分岐と一致させる
    var moveKeysLabel: String {
        switch self {
        case .bottomBar: return "← →"
        case .commandPalette: return "↑ ↓"
        }
    }

    var previousKeyLabel: String {
        switch self {
        case .bottomBar: return "←"
        case .commandPalette: return "↑"
        }
    }

    var nextKeyLabel: String {
        switch self {
        case .bottomBar: return "→"
        case .commandPalette: return "↓"
        }
    }
}

enum PanelStylePreferences {
    private static let key = "panel.style"

    /// 設定を変えていない利用者の見た目を変えないよう、既定は従来の下端バーにする
    static func load() -> PanelStyle {
        UserDefaults.standard.string(forKey: key).flatMap(PanelStyle.init(rawValue:)) ?? .bottomBar
    }

    static func save(_ style: PanelStyle) {
        UserDefaults.standard.set(style.rawValue, forKey: key)
    }
}
