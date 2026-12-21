import AppKit
import ApplicationServices

/// 前面のアプリで文字を入力している位置を、アクセシビリティ API で調べる。
/// キャレットの位置、それが分からなければ入力欄の枠、の順に探す。
///
/// どちらも返さないアプリ（一部の Electron 製アプリなど）や、アクセシビリティの許可が無いときは
/// nil を返す。呼び出し側はマウスポインタの位置へ切り替える
enum CaretLocator {
    /// 問い合わせを待つ上限（秒）。相手のアプリが固まっていても、パネルを開くのを待たせない
    private static let messagingTimeout: Float = 0.15
    /// キャレットとして受け入れる高さの上限。これより高い矩形は、キャレットではなく
    /// 入力欄全体などを返してきたとみなして捨てる
    private static let maxCaretHeight: CGFloat = 200

    /// 入力欄として受け入れる高さの上限。これより高い入力欄（エディタの本文など）は、
    /// 枠の下端が入力している位置から遠く離れるため、起点に使わない
    private static let maxInputFieldHeight: CGFloat = 200
    /// 入力欄とみなす役割。フォーカスのある要素がこれ以外（ウェブページ全体や窓など）のときは、
    /// 枠が入力している位置を表さないため、起点に使わない
    private static let inputFieldRoles: Set<String> = [
        kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole,
    ]

    /// Electron が用意している、アクセシビリティの情報を作らせる属性
    private static let manualAccessibilityAttribute = "AXManualAccessibility"
    /// 合図を送り済みのプロセス。同じアプリへ開くたびに送り直さないために覚えておく
    /// （パネルを開く処理からだけ呼ばれるので、触るのはメインスレッドだけ）
    private static var manualAccessibilityRequested: Set<pid_t> = []

    /// パレットを開く起点を AppKit の画面座標（左下が原点）で返す。
    /// キャレットの矩形が分かればそれを、分からなければフォーカスのある入力欄の枠を返す
    static func inputAnchorRect() -> NSRect? {
        guard AXIsProcessTrusted() else { return nil }
        guard let bounds = inputBounds() else {
            requestManualAccessibility()
            return nil
        }
        return appKitRect(fromAccessibility: bounds)
    }

    private static func inputBounds() -> CGRect? {
        guard let focused = focusedElement() else { return nil }
        AXUIElementSetMessagingTimeout(focused, messagingTimeout)
        return caretBounds(of: focused) ?? inputFieldBounds(of: focused)
    }

    /// Electron 製のアプリは、求められるまで入力位置の情報を作らない。位置を取れなかった
    /// 前面のアプリへ、情報を作るよう合図（`AXManualAccessibility`）を送っておく。
    /// 情報ができるのは合図のあとなので、効くのは次に開くときから。
    /// Electron 製でないアプリはこの属性を持たず、設定は失敗するだけで何も起きない
    private static func requestManualAccessibility() {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return }
        let processID = frontmost.processIdentifier
        guard !manualAccessibilityRequested.contains(processID) else { return }
        manualAccessibilityRequested.insert(processID)

        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        AXUIElementSetAttributeValue(application, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
    }

    /// フォーカスのある要素。システム全体への問い合わせに答えないアプリがあるため、
    /// 失敗したら前面のアプリへ直接問い合わせる
    private static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        if let element = focusedElement(of: systemWide) { return element }

        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return nil }
        let application = AXUIElementCreateApplication(frontmost.processIdentifier)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        return focusedElement(of: application)
    }

    private static func focusedElement(of parent: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(parent, kAXFocusedUIElementAttribute as CFString, &value)
        guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // 型は直前の行で確かめてある
        return (value as! AXUIElement)
    }

    /// キャレット（選択範囲）の矩形。アクセシビリティ API の座標で返す
    private static func caretBounds(of focused: AXUIElement) -> CGRect? {
        guard let rangeValue = attribute(kAXSelectedTextRangeAttribute, of: focused),
              CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return nil }

        if let bounds = bounds(for: range, of: focused) { return bounds }
        // 長さ 0 の範囲には矩形を返さないアプリがある。キャレットの前の 1 文字（無ければ後ろの
        // 1 文字）の矩形を取り、キャレット側の端を使う
        guard range.length == 0 else { return nil }
        if range.location > 0,
           let previous = bounds(for: CFRange(location: range.location - 1, length: 1), of: focused) {
            return CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
        }
        if let next = bounds(for: CFRange(location: range.location, length: 1), of: focused) {
            return CGRect(x: next.minX, y: next.minY, width: 0, height: next.height)
        }
        return nil
    }

    private static func bounds(for range: CFRange, of focused: AXUIElement) -> CGRect? {
        var range = range
        guard let rangeValue = AXValueCreate(.cfRange, &range) else { return nil }
        var boundsValue: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            focused,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsValue
        )
        guard result == .success, let boundsValue,
              CFGetTypeID(boundsValue) == AXValueGetTypeID() else { return nil }

        var bounds = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &bounds) else { return nil }
        // 位置を持たないアプリは、高さ 0 の矩形を成功として返すことがある
        guard bounds.height > 0, bounds.height <= maxCaretHeight else { return nil }
        return bounds
    }

    /// フォーカスのある入力欄の枠。アクセシビリティ API の座標で返す
    private static func inputFieldBounds(of focused: AXUIElement) -> CGRect? {
        let role = attribute(kAXRoleAttribute, of: focused) as? String ?? "(役割なし)"
        guard inputFieldRoles.contains(role) else { return nil }
        guard let positionValue = attribute(kAXPositionAttribute, of: focused),
              let sizeValue = attribute(kAXSizeAttribute, of: focused),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        guard size.width > 0, size.height > 0, size.height <= maxInputFieldHeight else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    /// アクセシビリティ API の座標は主画面の左上が原点で下向き、AppKit は主画面の左下が原点で上向き
    private static func appKitRect(fromAccessibility rect: CGRect) -> NSRect? {
        guard let primaryScreen = NSScreen.screens.first else { return nil }
        return NSRect(
            x: rect.minX,
            y: primaryScreen.frame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}
