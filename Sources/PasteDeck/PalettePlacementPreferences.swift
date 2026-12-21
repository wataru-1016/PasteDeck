import Foundation

/// コンパクトパレットを開く位置
enum PalettePlacement: String, CaseIterable {
    /// 画面の中央やや上（従来の位置）
    case screenCenter
    /// 文字を入力している位置のすぐ下。キャレットが分からないときは入力欄の下、それも分からないときはマウスポインタの位置
    case cursor

    /// メニューに出す名前
    var title: String {
        switch self {
        case .screenCenter: return "画面の中央"
        case .cursor: return "カーソル位置"
        }
    }
}

enum PalettePlacementPreferences {
    private static let key = "panel.compactPalettePlacement"

    /// 設定を変えていない利用者の見た目を変えないよう、既定は従来の画面の中央にする
    static func load() -> PalettePlacement {
        UserDefaults.standard.string(forKey: key).flatMap(PalettePlacement.init(rawValue:)) ?? .screenCenter
    }

    static func save(_ placement: PalettePlacement) {
        UserDefaults.standard.set(placement.rawValue, forKey: key)
    }
}
