import CoreGraphics
import PasteCore

private let chrome = CGSize(width: 80, height: 170)
private let minimum = CGSize(width: 1000, height: 600)
private let maximum = CGSize(width: 1480, height: 945)

private func window(_ width: CGFloat, _ height: CGFloat, maximum: CGSize = maximum) -> CGSize {
    ImageEditWindowRules.windowSize(
        forImageSize: CGSize(width: width, height: height),
        chrome: chrome,
        minimum: minimum,
        maximum: maximum
    )
}

/// 窓の中で画像が何分の 1 に縮むか。1 なら等倍
private func scale(_ width: CGFloat, _ height: CGFloat, in window: CGSize) -> CGFloat {
    ImageEditRules.fit(
        sourceSize: CGSize(width: width, height: height),
        in: CGSize(width: window.width - chrome.width, height: window.height - chrome.height)
    ).scale
}

func runImageEditWindowTests(_ t: TestHarness) {
    t.run("画像編集の窓は、小さな画像では下限、大きな画像では上限になる") { t in
        t.expect(window(100, 80) == minimum, "小さな画像")
        t.expect(window(920, 430) == minimum, "下限の窓にちょうど収まる画像")
        t.expect(window(5000, 2500).width == maximum.width, "横幅で縮む画像は幅が上限")
        t.expect(window(5000, 5000).height == maximum.height, "高さで縮む画像は高さが上限")
        t.expect(window(1400, 775) == maximum, "上限の窓にちょうど収まる画像")
    }

    t.run("画像編集の窓は、間の大きさの画像にはぴったり合わせる") { t in
        t.expect(window(1200, 600) == CGSize(width: 1280, height: 770), "幅も高さも画像に合わせる")
        t.expect(window(921, 431) == CGSize(width: 1001, height: 601), "下限を 1 超えた分だけ広がる")
        t.expect(window(1200, 100) == CGSize(width: 1280, height: 600), "横長は、幅だけ画像に合わせる")
        t.expect(window(300, 700) == CGSize(width: 1000, height: 870), "縦長は、高さだけ画像に合わせる")
        t.expect(window(8000, 800) == CGSize(width: 1480, height: 600), "縮んで低くなる画像は、縮んだ後の高さで決める")
        t.expect(window(800, 8000) == CGSize(width: 1000, height: 945), "縮んで細くなる画像は、縮んだ後の幅で決める")
    }

    t.run("画像編集の窓を縮めても、画像は上限の窓と同じ倍率で見える") { t in
        let sizes: [(CGFloat, CGFloat)] = [
            (100, 80), (1200, 600), (1399, 774), (1401, 776), (1600, 1000), (3420, 2224),
            (2224, 3420), (8000, 800), (800, 8000), (1333, 2777), (5000, 5000),
        ]
        for (width, height) in sizes {
            let fitted = scale(width, height, in: window(width, height))
            let largest = scale(width, height, in: maximum)
            t.expect(abs(fitted - largest) < 0.000_001, "\(width) × \(height): \(fitted) と \(largest)")
        }
    }

    t.run("画像編集の窓は、画像の大きさが分からない間は下限にする") { t in
        let size = ImageEditWindowRules.windowSize(
            forImageSize: nil, chrome: chrome, minimum: minimum, maximum: maximum
        )
        t.expect(size == minimum, "読み込み中と、読み込めなかったとき")
    }

    t.run("画像編集の窓は、狭い画面では下限より画面を優先する") { t in
        let screen = CGSize(width: 900, height: 560)
        t.expect(window(100, 80, maximum: screen) == screen, "小さな画像")
        t.expect(window(5000, 5000, maximum: screen) == screen, "大きな画像")
        t.expect(window(100, 80, maximum: CGSize(width: 60, height: 100)) == CGSize(width: 60, height: 100), "道具も入らない大きさ")
    }
}
