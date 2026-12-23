import Foundation
import PasteCore

extension PaletteSize {
    /// 設定画面に出す名前
    var title: String {
        switch self {
        case .automatic: return "自動（画面に合わせる）"
        case .standard: return "標準（100%）"
        case .percent125: return "125%"
        case .percent150: return "150%"
        case .percent175: return "175%"
        case .percent200: return "200%"
        }
    }
}

enum PaletteSizePreferences {
    private static let key = "panel.paletteSize"

    /// フル HD までの画面では標準と同じ大きさになるため、既定は画面に合わせる `automatic`
    static let defaultSize = PaletteSize.automatic

    static func load() -> PaletteSize {
        UserDefaults.standard.string(forKey: key).flatMap(PaletteSize.init(rawValue:)) ?? defaultSize
    }

    static func save(_ size: PaletteSize) {
        UserDefaults.standard.set(size.rawValue, forKey: key)
    }
}
