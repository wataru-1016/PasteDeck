import Foundation

enum ScreenshotPreferences {
    static var screenshotCaptureEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "screenshotCaptureEnabled") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "screenshotCaptureEnabled") }
    }
    static var finderImageImportEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "finderImageImportEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "finderImageImportEnabled") }
    }
}
