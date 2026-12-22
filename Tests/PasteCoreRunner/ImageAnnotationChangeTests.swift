import CoreGraphics
import Foundation
import PasteCore

private let imageSize = CGSize(width: 1000, height: 1000)

/// 1 手ずつ加えた内容。受け付けない手が混じっていれば失敗にする
private func placed(_ strokes: [ImageStroke], _ t: TestHarness) throws -> ImageEditContent {
    try strokes.reduce(ImageEditContent.empty) { content, stroke in
        try t.require(content.applying(.stroke(stroke), imageSize: imageSize), "\(stroke.tool) を置ける")
    }
}

private func stamp(at point: CGPoint, color: StrokeColor = .marker) -> ImageStroke {
    ImageStroke(tool: .stamp, points: [point], lineWidth: 6, color: color, stampNumber: 1, stampDiameter: 36)
}

private func numbers(in content: ImageEditContent) -> [Int?] {
    content.strokes.filter { $0.tool == .stamp }.map(\.stampNumber)
}

func runImageAnnotationChangeTests(_ t: TestHarness) {
    print("ImageEditContent（置いた注釈の変更・削除・番号）:")

    let redaction = ImageStroke(tool: .redaction, points: [.zero, CGPoint(x: 100, y: 100)], lineWidth: 6)
    let mosaic = ImageStroke(tool: .mosaic, points: [.zero, CGPoint(x: 100, y: 100)], lineWidth: 6)
    let arrow = ImageStroke(tool: .arrow, points: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 90)], lineWidth: 6)

    t.run("写しは、渡さなかった値をすべて引き継ぐ") { t in
        let original = ImageStroke(
            tool: .stamp, points: [.zero], lineWidth: 9, color: StrokeColor.choices[1].color,
            text: "x", fontSize: 50, stampNumber: 7, stampDiameter: 44
        )
        t.expect(original.with() == original, "何も渡さなければ同じ")
        let changed = original.with(lineWidth: 3)
        t.expect(changed.fontSize == 50 && changed.stampNumber == 7 && changed.stampDiameter == 44, "太さを変えてもほかは残る")
    }

    t.run("途中の注釈だけを動かし、取り消すとその位置だけが戻る") { t in
        let content = try placed([redaction, arrow, stamp(at: CGPoint(x: 200, y: 200)), stamp(at: CGPoint(x: 300, y: 300))], t)
        let id = content.annotations[1].id
        let shifted = arrow.with(points: [CGPoint(x: 50, y: 10), CGPoint(x: 130, y: 90)])
        let next = try t.require(content.replacing(id, with: shifted), "矢印を置き換えられる")

        t.expect(next.strokes[1] == shifted, "矢印が動く")
        t.expect(next.annotations.map(\.id) == content.annotations.map(\.id), "並び順と識別子は変わらない")
        t.expect([0, 2, 3].allSatisfy { next.strokes[$0] == content.strokes[$0] }, "ほかの注釈は変わらない")
        let history = ImageEditHistory(content).recording(next)
        t.expect(history.undone().current == content, "1 回の取り消しで元の位置に戻る")
    }

    t.run("途中の注釈だけを消せて、取り消すと元の順番に戻る") { t in
        let content = try placed([redaction, arrow, stamp(at: CGPoint(x: 200, y: 200))], t)
        let next = try t.require(content.removing(content.annotations[1].id), "消せる")
        t.expect(next.strokes.map(\.tool) == [.redaction, .stamp], "矢印だけが消える")
        t.expect(ImageEditHistory(content).recording(next).undone().current == content, "取り消すと戻る")
    }

    t.run("黒塗りとモザイクは、消すことも変えることもできない") { t in
        let content = try placed([redaction, mosaic], t)
        for annotation in content.annotations {
            let moved = annotation.stroke.with(points: [.zero, CGPoint(x: 50, y: 50)])
            t.expect(content.editableAnnotation(annotation.id) == nil, "\(annotation.stroke.tool) は対象にならない")
            t.expect(content.replacing(annotation.id, with: moved) == nil, "\(annotation.stroke.tool) は動かせない")
            t.expect(content.removing(annotation.id) == nil, "\(annotation.stroke.tool) は消せない")
            t.expect(content.recoloring(annotation.id, to: .marker) == nil, "\(annotation.stroke.tool) の色は変わらない")
            t.expect(content.reweighting(annotation.id, to: .bold, imageSize: imageSize) == nil, "\(annotation.stroke.tool) の太さは変わらない")
        }
    }

    t.run("形が成り立たない変更と、別の道具への置き換えは受け付けない") { t in
        let content = try placed([arrow], t)
        let id = content.annotations[0].id
        t.expect(content.replacing(id, with: arrow.with(points: [.zero, CGPoint(x: 1, y: 1)])) == nil, "短すぎる矢印")
        t.expect(content.replacing(id, with: redaction) == nil, "矢印を黒塗りにはできない")
        t.expect(content.replacing(UUID(), with: arrow) == nil, "無い注釈")
    }

    t.run("番号を消すと詰まり、取り消すと戻る") { t in
        let content = try placed((1...3).map { stamp(at: CGPoint(x: $0 * 100, y: 100)) }, t)
        t.expect(numbers(in: content) == [1, 2, 3], "置いた順に 1、2、3")
        let next = try t.require(content.removing(content.annotations[1].id), "2 を消せる")
        t.expect(numbers(in: next) == [1, 2], "残りが 1、2 になる")
        t.expect(ImageEditRules.nextStampNumber(in: next) == 3, "次に置く番号は 3")
        t.expect(numbers(in: ImageEditHistory(content).recording(next).undone().current) == [1, 2, 3], "取り消すと 1、2、3")
    }

    t.run("開始番号を変えると、置いてある番号がすべて変わる") { t in
        let content = try placed([stamp(at: CGPoint(x: 100, y: 100)), arrow, stamp(at: CGPoint(x: 200, y: 100))], t)
        let next = content.numberingStamps(from: 5)
        t.expect(numbers(in: next) == [5, 6], "5 から振り直す")
        t.expect(next.annotations.map(\.id) == content.annotations.map(\.id), "識別子は変わらない")
        t.expect(ImageEditRules.nextStampNumber(in: next) == 7, "次は 7")
        t.expect(content.numberingStamps(from: 0).stampStart == 0, "0 から始められる")
        t.expect(content.numberingStamps(from: -5).stampStart == 0, "負の数は 0 に丸める")
        t.expect(content.numberingStamps(from: 5000).stampStart == 999, "大きすぎる数は 999 に丸める")
    }

    t.run("開始番号は、切り抜き・追加・削除のあとも引き継ぐ") { t in
        let started = ImageEditContent.empty.numberingStamps(from: 10)
        let first = try t.require(started.applying(.stroke(stamp(at: CGPoint(x: 100, y: 100))), imageSize: imageSize), "置ける")
        let second = try t.require(first.applying(.stroke(stamp(at: CGPoint(x: 900, y: 900))), imageSize: imageSize), "置ける")
        let cropped = try t.require(second.applying(.crop(CGRect(x: 0, y: 0, width: 500, height: 500)), imageSize: imageSize), "切り抜ける")
        t.expect(numbers(in: cropped) == [10, 11], "切り抜きの外の番号も数に入る")
        t.expect(ImageEditRules.nextStampNumber(in: cropped) == 12, "次は 12")
        let removed = try t.require(cropped.removing(cropped.annotations[0].id), "消せる")
        t.expect(numbers(in: removed) == [10] && removed.crop == cropped.crop, "消しても開始番号と切り抜きは残る")
    }

    t.run("色は選んだ注釈だけに効き、番号ならすべての番号に効く") { t in
        let green = StrokeColor.choices[2].color
        let content = try placed([arrow, arrow, stamp(at: CGPoint(x: 100, y: 100)), stamp(at: CGPoint(x: 200, y: 100))], t)
        let one = try t.require(content.recoloring(content.annotations[1].id, to: green), "矢印の色を変えられる")
        t.expect(one.strokes.map { $0.color == green } == [false, true, false, false], "選んだ矢印だけが変わる")
        let all = try t.require(content.recoloring(content.annotations[2].id, to: green), "番号の色を変えられる")
        t.expect(all.strokes.map { $0.color == green } == [false, false, true, true], "番号はすべて変わる")
        t.expect(numbers(in: all) == [1, 2], "番号の値は変わらない")
    }

    t.run("ハイライターの色を変えても、半透明のまま") { t in
        let marker = ImageStroke(tool: .highlighter, points: [.zero, CGPoint(x: 90, y: 0)], lineWidth: 6)
        let content = try placed([marker], t)
        let next = try t.require(content.recoloring(content.annotations[0].id, to: StrokeColor.choices[3].color), "変えられる")
        t.expect(next.strokes[0].color.alpha == 0.4 && next.strokes[0].color.blue == StrokeColor.choices[3].color.blue, "色だけが変わる")
    }

    t.run("太さは線幅から逆に求められる") { t in
        for size in [CGSize(width: 80, height: 60), CGSize(width: 1600, height: 900), CGSize(width: 6000, height: 6000)] {
            for weight in StrokeWeight.allCases {
                let lineWidth = ImageEditRules.lineWidth(forImageSize: size, weight: weight)
                t.expect(ImageEditRules.weight(forLineWidth: lineWidth, imageSize: size) == weight, "\(size) の \(weight)")
            }
        }
    }

    t.run("番号の大きさはすべてに効き、端の番号は内側に収まる") { t in
        let content = try placed([stamp(at: CGPoint(x: 18, y: 500)), stamp(at: CGPoint(x: 500, y: 500))], t)
        let next = try t.require(content.reweighting(content.annotations[1].id, to: .bold, imageSize: imageSize), "大きくできる")
        let expected = ImageEditRules.stampDiameter(lineWidth: ImageEditRules.lineWidth(forImageSize: imageSize, weight: .bold))
        t.expect(next.strokes.allSatisfy { $0.stampDiameter == expected }, "どちらも同じ大きさになる")
        t.expect(next.strokes[0].points == [CGPoint(x: expected / 2, y: 500)], "端の番号は切れない位置へ寄る")
        t.expect(next.strokes[1].points == [CGPoint(x: 500, y: 500)], "中ほどの番号は動かない")

        let cropped = try t.require(content.applying(.crop(CGRect(x: 300, y: 300, width: 400, height: 400)), imageSize: imageSize), "切り抜ける")
        let resized = try t.require(cropped.reweighting(cropped.annotations[1].id, to: .bold, imageSize: imageSize), "大きくできる")
        t.expect(resized.strokes[0].points == [CGPoint(x: 18, y: 500)], "切り抜きの外の番号を中へ引き込まない")
    }

    t.run("置いてから消しただけなら保存しない") { t in
        let content = try placed([arrow], t)
        let removed = try t.require(content.removing(content.annotations[0].id), "消せる")
        t.expect(ImageEditRules.shouldSave(content), "置いてあれば保存する")
        t.expect(!ImageEditRules.shouldSave(removed), "消したあとは保存しない")
        t.expect(!ImageEditRules.shouldSave(removed.numberingStamps(from: 5)), "開始番号を変えただけでは保存しない")
    }
}
