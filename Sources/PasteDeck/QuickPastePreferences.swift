import Foundation

enum QuickPastePreferences {
    private static let holdKey = "quickPaste.holdSelectEnabled"
    private static let doubleCopyKey = "quickPaste.doubleCopyEditEnabled"

    static func loadHoldSelectEnabled() -> Bool {
        UserDefaults.standard.object(forKey: holdKey) as? Bool ?? true
    }

    static func save(holdSelectEnabled: Bool) {
        UserDefaults.standard.set(holdSelectEnabled, forKey: holdKey)
    }

    static func loadDoubleCopyEditEnabled() -> Bool {
        UserDefaults.standard.object(forKey: doubleCopyKey) as? Bool ?? false
    }

    static func save(doubleCopyEditEnabled: Bool) {
        UserDefaults.standard.set(doubleCopyEditEnabled, forKey: doubleCopyKey)
    }
}
