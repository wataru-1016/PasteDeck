import Foundation
import PasteCore

func runReadableColorRulesTests(_ t: TestHarness) {
    t.run("白と黒のコントラスト比は 21 になる") { t in
        t.expect(abs(ReadableRGB.white.contrast(with: .black) - 21) < 0.01, "21:1")
        t.expect(abs(ReadableRGB.white.contrast(with: .white) - 1) < 0.01, "同じ色は 1:1")
    }

    t.run("どのアクセントカラーでも、白い文字と、明暗それぞれの地に対して読める濃さになる") { t in
        // システム設定で選べる色（青・紫・ピンク・赤・オレンジ・黄・緑・グラファイト）
        let accents: [UInt32] = [0x007AFF, 0xA550A7, 0xF74F9E, 0xFF5257, 0xF7821B, 0xFFC726, 0x62BA46, 0x8C8C8C]
        let opponents: [UInt32] = [0xFFFFFF, 0xF5F5F7, 0x1C1C1E]
        for accent in accents {
            for opponent in opponents {
                for ratio in [4.5, 7.0] {
                    let opponentColor = ReadableRGB(hex: opponent)
                    let result = ReadableColorRules.adjusted(
                        ReadableRGB(hex: accent), against: opponentColor, minimumRatio: ratio
                    )
                    t.expect(
                        result.contrast(with: opponentColor) >= ratio,
                        String(format: "%06X と %06X が %.1f:1 以上", accent, opponent, ratio)
                    )
                }
            }
        }
    }

    t.run("すでに読める色は変えない") { t in
        let navy = ReadableRGB(hex: 0x0A3A80)
        t.expect(
            ReadableColorRules.adjusted(navy, against: .white, minimumRatio: 4.5) == navy,
            "そのまま返る"
        )
    }
}
