import CoreGraphics
import Foundation
import PasteCore

private func stroke(_ tool: ImageTool, _ points: [CGPoint], lineWidth: CGFloat = 6) -> ImageStroke {
    ImageStroke(tool: tool, points: points, lineWidth: lineWidth)
}

/// 描き込みを並べた内容。加えるときの検証を通さずに作る
private func content(_ strokes: [ImageStroke], crop: CGRect? = nil) -> ImageEditContent {
    ImageEditContent(annotations: strokes.map { ImageAnnotation(stroke: $0) }, crop: crop)
}

/// 操作を 1 手ずつ加えて記録した履歴。受け付けない手が 1 つでもあれば nil
private func recorded(_ edits: [ImageEdit], imageSize: CGSize) -> ImageEditHistory? {
    var history = ImageEditHistory()
    for edit in edits {
        guard let next = history.current.applying(edit, imageSize: imageSize) else { return nil }
        history = history.recording(next)
    }
    return history
}

func runImageEditContentTests(_ t: TestHarness) {
    print("ImageEditContent（編集中の内容と取り消し）:")

    let pen = stroke(.pen, [CGPoint(x: 5, y: 5)])
    let arrow = stroke(.arrow, [.zero, CGPoint(x: 50, y: 50)])

    t.run("切り抜きがなければ画像全体が対象") { t in
        let size = CGSize(width: 800, height: 600)
        let rect = ImageEditRules.cropRect(in: .empty, imageSize: size)
        t.expect(rect == CGRect(origin: .zero, size: size), "画像全体を返す")

        let onlyStroke = ImageEditRules.cropRect(
            in: content([stroke(.pen, [CGPoint(x: 1, y: 1)])]),
            imageSize: size
        )
        t.expect(onlyStroke == CGRect(origin: .zero, size: size), "描き込みだけなら全体のまま")
    }

    t.run("切り抜きは最後のものが効き、取り消すと 1 つ前へ戻る") { t in
        let size = CGSize(width: 800, height: 600)
        let first = CGRect(x: 0, y: 0, width: 400, height: 300)
        let second = CGRect(x: 100, y: 100, width: 200, height: 150)
        let history = try t.require(
            recorded([.crop(first), .stroke(arrow), .crop(second)], imageSize: size),
            "3 手とも受け付ける"
        )

        t.expect(ImageEditRules.cropRect(in: history.current, imageSize: size) == second, "最後の切り抜きが効く")
        t.expect(
            ImageEditRules.cropRect(in: history.undone().current, imageSize: size) == first,
            "取り消すと 1 つ前の切り抜きへ戻る"
        )
    }

    t.run("画像からはみ出した切り抜きは画像の内側へ収める") { t in
        let size = CGSize(width: 100, height: 100)
        let rect = ImageEditRules.cropRect(
            in: content([], crop: CGRect(x: 50, y: 50, width: 200, height: 200)),
            imageSize: size
        )
        t.expect(rect == CGRect(x: 50, y: 50, width: 50, height: 50), "画像の外側は落とす")
    }

    t.run("描き込みだけを取り出す") { t in
        let edited = content(
            [pen, stroke(.redaction, [.zero, CGPoint(x: 10, y: 10)])],
            crop: CGRect(x: 0, y: 0, width: 10, height: 10)
        )
        t.expect(edited.strokes.count == 2, "切り抜きは含まない")
        t.expect(edited.strokes.first == pen, "順序を保つ")
    }

    t.run("描き込みは識別子付きの注釈として置いた順に積む") { t in
        let size = CGSize(width: 200, height: 200)
        let first = try t.require(ImageEditContent.empty.applying(.stroke(pen), imageSize: size), "ペンを受け付ける")
        let second = try t.require(first.applying(.stroke(arrow), imageSize: size), "矢印を受け付ける")

        t.expect(second.strokes == [pen, arrow], "置いた順に並ぶ")
        t.expect(second.annotations[0].id == first.annotations[0].id, "前に置いた注釈の識別子は変わらない")
        t.expect(Set(second.annotations.map(\.id)).count == 2, "注釈ごとに識別子が異なる")
        t.expect(first.strokes == [pen], "元の内容は書き換えない")
    }

    t.run("誤クリック相当の描き込みと小さすぎる切り抜きは内容を変えない") { t in
        let size = CGSize(width: 200, height: 200)
        t.expect(
            ImageEditContent.empty.applying(.stroke(stroke(.arrow, [.zero, CGPoint(x: 1, y: 1)])), imageSize: size) == nil,
            "短すぎる矢印は置かない"
        )
        t.expect(
            ImageEditContent.empty.applying(.crop(CGRect(x: 0, y: 0, width: 4, height: 100)), imageSize: size) == nil,
            "細すぎる切り抜きは受け付けない"
        )
    }

    t.run("切り抜きは今の範囲と重なる部分だけを残す") { t in
        let size = CGSize(width: 800, height: 600)
        let first = try t.require(
            ImageEditContent.empty.applying(.crop(CGRect(x: 0, y: 0, width: 400, height: 300)), imageSize: size),
            "1 回目を受け付ける"
        )
        let second = try t.require(
            first.applying(.crop(CGRect(x: 300, y: 200, width: 400, height: 300)), imageSize: size),
            "2 回目を受け付ける"
        )

        t.expect(
            ImageEditRules.cropRect(in: second, imageSize: size) == CGRect(x: 300, y: 200, width: 100, height: 100),
            "今の範囲と重なる部分に絞る"
        )
        t.expect(
            first.applying(.crop(CGRect(x: 500, y: 400, width: 100, height: 100)), imageSize: size) == nil,
            "今の範囲の外は受け付けない"
        )
    }

    t.run("取り消すと 1 手前の内容に戻る") { t in
        let history = try t.require(
            recorded([.stroke(pen), .stroke(arrow)], imageSize: CGSize(width: 200, height: 200)),
            "2 手とも受け付ける"
        )
        t.expect(history.canUndo, "取り消せる")

        let once = history.undone()
        t.expect(once.current.strokes == [pen], "最後の 1 手だけが戻る")

        let twice = once.undone()
        t.expect(twice.current == .empty && !twice.canUndo, "最初まで戻ると取り消せない")
        t.expect(twice.undone() == twice, "それ以上は何も変わらない")
        t.expect(history.current.strokes == [pen, arrow], "元の履歴は書き換えない")
    }

    t.run("取り消した手を、取り消したのと逆の順にやり直せる") { t in
        let history = try t.require(
            recorded([.stroke(pen), .stroke(arrow)], imageSize: CGSize(width: 200, height: 200)),
            "2 手とも受け付ける"
        )
        t.expect(!history.canRedo && history.redone() == history, "取り消す前はやり直せない")

        let undone = history.undone().undone()
        t.expect(undone.canRedo, "取り消したあとはやり直せる")
        let once = undone.redone()
        t.expect(once.current.strokes == [pen], "最後に取り消した手から戻る")
        t.expect(once.canUndo && once.canRedo, "途中では、取り消しもやり直しもできる")
        t.expect(once.redone() == history, "すべてやり直すと、取り消す前と同じになる")
        t.expect(!once.redone().canRedo, "最後まで戻るとやり直せない")
    }

    t.run("取り消したあとに新しい手を加えると、やり直せなくなる") { t in
        let size = CGSize(width: 200, height: 200)
        let undone = try t.require(recorded([.stroke(pen)], imageSize: size), "受け付ける").undone()
        t.expect(undone.recording(undone.current).canRedo, "内容が変わらない手では、やり直せるまま")

        let next = try t.require(undone.current.applying(.stroke(arrow), imageSize: size), "受け付ける")
        let recorded = undone.recording(next)
        t.expect(!recorded.canRedo, "新しい手を加えたら、やり直せない")
        t.expect(recorded.redone().current.strokes == [arrow], "やり直しても新しい内容のまま")
    }

    t.run("内容が変わらない手は履歴に積まない") { t in
        t.expect(!ImageEditHistory().recording(.empty).canUndo, "同じ内容では取り消しの手が増えない")
    }
}
