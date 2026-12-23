import CoreGraphics
import PasteCore

private let paletteSize = CGSize(width: 840, height: 600)
private let margin: CGFloat = 16

private func scale(_ size: PaletteSize, _ width: CGFloat, _ height: CGFloat) -> CGFloat {
    PaletteSizeRules.scale(
        for: size,
        paletteSize: paletteSize,
        visibleSize: CGSize(width: width, height: height),
        margin: margin
    )
}

func runPaletteSizeTests(_ t: TestHarness) {
    t.run("パレットの大きさの自動は、フル HD までの画面では標準のまま") { t in
        t.expect(scale(.automatic, 1440, 860) == 1, "MacBook Air 13 インチ")
        t.expect(scale(.automatic, 1512, 945) == 1, "MacBook Pro 14 インチ")
        t.expect(scale(.automatic, 1920, 1050) == 1, "フル HD")
    }

    t.run("パレットの大きさの自動は、大きな画面ほど拡大する") { t in
        t.expect(scale(.automatic, 2560, 1410) == 1.2, "WQHD")
        t.expect(scale(.automatic, 3440, 1410) == 1.2, "横長の WQHD は、高さで決める")
        t.expect(scale(.automatic, 3840, 2130) == 1.65, "4K を等倍で使う画面")
        t.expect(scale(.automatic, 7680, 4290) == 2, "200% を超えて広げない")
    }

    t.run("パレットの大きさの自動は、縦置きの画面では幅で決める") { t in
        t.expect(scale(.automatic, 1440, 2530) == 1, "縦置きの WQHD")
        t.expect(scale(.automatic, 2160, 3810) < 1.2, "縦置きの 4K")
    }

    t.run("パレットの大きさは、選んだ倍率になる") { t in
        let expected: [(PaletteSize, CGFloat)] = [
            (.standard, 1), (.percent125, 1.25), (.percent150, 1.5), (.percent175, 1.75), (.percent200, 2),
        ]
        for (size, value) in expected {
            t.expect(scale(size, 3440, 1410) == value, "\(size.rawValue)")
        }
        t.expect(expected.count + 1 == PaletteSize.allCases.count, "自動のほかの選択肢をすべて確かめている")
    }

    t.run("パレットの大きさは、画面に収まる倍率まで下げる") { t in
        t.expect(scale(.percent200, 1512, 945) == 1.5, "高さで決まる")
        t.expect(scale(.percent200, 1200, 1900) == 1.35, "幅で決まる")
        t.expect(scale(.percent125, 1512, 945) == 1.25, "収まる倍率はそのまま")

        for size in PaletteSize.allCases {
            for (width, height) in [(1280, 775), (1512, 945), (1920, 1050), (1200, 1900), (3440, 1410)] as [(CGFloat, CGFloat)] {
                let value = scale(size, width, height)
                t.expect(
                    paletteSize.width * value <= width - margin * 2 && paletteSize.height * value <= height - margin * 2,
                    "\(size.rawValue) が \(width) × \(height) に収まる"
                )
            }
        }
    }

    t.run("パレットの大きさは、標準でも収まらない画面で標準より縮めない") { t in
        for size in PaletteSize.allCases {
            t.expect(scale(size, 800, 500) == 1, "\(size.rawValue)")
        }
    }
}
