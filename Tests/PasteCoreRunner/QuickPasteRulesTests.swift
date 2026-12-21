import Foundation
import PasteCore

func runQuickPasteRulesTests(_ t: TestHarness) {
    print("QuickPasteRules:")
    t.run("単押しでは修飾キーを離してもパネルを閉じない") { t in
        var state = HoldSelectStateMachine()
        state.openedByHotkey(modifiersHeld: true)
        t.expect(state.phase == .awaitingCycle, "待機状態")
        t.expect(state.modifiersReleased() == .none, "単押し")
        t.expect(state.phase == .inactive, "終了")
    }
    t.run("ホールド連打で進み、離すと決定する") { t in
        var state = HoldSelectStateMachine()
        state.openedByHotkey(modifiersHeld: true)
        t.expect(state.hotkeyPressedAgain() == .moveNext, "次へ")
        t.expect(state.phase == .cycling, "選択中")
        t.expect(state.hotkeyPressedAgain() == .moveNext, "もう一度次へ")
        t.expect(state.modifiersReleased() == .confirmPaste, "貼り付け")
        t.expect(state.phase == .inactive, "終了")
    }
    t.run("ホールドは esc と reset で中止できる") { t in
        var state = HoldSelectStateMachine()
        state.openedByHotkey(modifiersHeld: true)
        t.expect(state.cancelByEscape() == .cancelAndClose, "待機中の中止")
        state.openedByHotkey(modifiersHeld: true)
        _ = state.hotkeyPressedAgain()
        t.expect(state.cancelByEscape() == .cancelAndClose, "選択中の中止")
        state.openedByHotkey(modifiersHeld: true)
        state.reset()
        t.expect(state.phase == .inactive, "リセット")
    }
    t.run("非アクティブ時は操作しない") { t in
        var state = HoldSelectStateMachine()
        state.openedByHotkey(modifiersHeld: false)
        t.expect(state.hotkeyPressedAgain() == .none, "連打なし")
        t.expect(state.modifiersReleased() == .none, "決定なし")
        t.expect(state.cancelByEscape() == .none, "中止なし")
    }
    t.run("必須修飾キーの全離しを判定する") { t in
        let required: HotkeyShortcut.Modifiers = [.command, .shift]
        t.expect(!HoldSelectStateMachine.areAllRequiredModifiersReleased(current: [.command, .option], required: required), "一部だけ離した")
        t.expect(HoldSelectStateMachine.areAllRequiredModifiersReleased(current: [.option], required: required), "必須キーを全離し")
        t.expect(HoldSelectStateMachine.areAllRequiredModifiersReleased(current: [.command], required: []), "必須キーなし")
    }
    t.run("同じ内容の時間窓の下限と上限で検知する") { t in
        let start = Date(timeIntervalSince1970: 100)
        for interval in [0.08, 0.25, 0.50] {
            var detector = DoubleCopyDetector()
            t.expect(!detector.record(contentHash: "a", at: start), "初回")
            t.expect(detector.record(contentHash: "a", at: start.addingTimeInterval(interval)), "時間窓 \(interval)")
        }
    }
    t.run("時間窓の前後と時刻逆転は検知しない") { t in
        let start = Date(timeIntervalSince1970: 100)
        for interval in [0.07, 0.51, -0.1] {
            var detector = DoubleCopyDetector()
            _ = detector.record(contentHash: "a", at: start)
            t.expect(!detector.record(contentHash: "a", at: start.addingTimeInterval(interval)), "時間外 \(interval)")
            t.expect(detector.record(contentHash: "a", at: start.addingTimeInterval(interval + 0.25)), "新しい基準時刻")
        }
    }
    t.run("別の内容は新しい基準になり、発火後の 3 回目は発火しない") { t in
        let start = Date(timeIntervalSince1970: 100)
        var detector = DoubleCopyDetector()
        _ = detector.record(contentHash: "a", at: start)
        t.expect(!detector.record(contentHash: "b", at: start.addingTimeInterval(0.2)), "別内容")
        t.expect(detector.record(contentHash: "b", at: start.addingTimeInterval(0.4)), "新しい内容で発火")
        t.expect(!detector.record(contentHash: "b", at: start.addingTimeInterval(0.6)), "発火後の初回")
        t.expect(detector.record(contentHash: "b", at: start.addingTimeInterval(0.8)), "次の組")
    }
    t.run("検知器の reset は前回の記録を消す") { t in
        let start = Date(timeIntervalSince1970: 100)
        var detector = DoubleCopyDetector()
        _ = detector.record(contentHash: "a", at: start)
        detector.reset()
        t.expect(!detector.record(contentHash: "a", at: start.addingTimeInterval(0.2)), "リセット後の初回")
        t.expect(detector.record(contentHash: "a", at: start.addingTimeInterval(0.4)), "リセット後の 2 回目")
    }
}
