import Foundation

public enum HoldSelectPhase: Equatable, Sendable { case inactive, awaitingCycle, cycling }
public enum HoldSelectAction: Equatable, Sendable { case none, moveNext, confirmPaste, cancelAndClose }

public struct HoldSelectStateMachine: Equatable, Sendable {
    public private(set) var phase: HoldSelectPhase = .inactive
    public init() {}
    public mutating func openedByHotkey(modifiersHeld: Bool) { phase = modifiersHeld ? .awaitingCycle : .inactive }
    public mutating func hotkeyPressedAgain() -> HoldSelectAction {
        guard phase != .inactive else { return .none }
        phase = .cycling
        return .moveNext
    }
    public mutating func modifiersReleased() -> HoldSelectAction {
        let action: HoldSelectAction = phase == .cycling ? .confirmPaste : .none
        phase = .inactive
        return action
    }
    public mutating func cancelByEscape() -> HoldSelectAction {
        guard phase != .inactive else { return .none }
        phase = .inactive
        return .cancelAndClose
    }
    public mutating func reset() { phase = .inactive }
    public static func areAllRequiredModifiersReleased(current: HotkeyShortcut.Modifiers, required: HotkeyShortcut.Modifiers) -> Bool {
        current.intersection(required).isEmpty
    }
}
