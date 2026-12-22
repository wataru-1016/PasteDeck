import CoreGraphics
import Foundation
import PasteCore

private let imageSize = CGSize(width: 1000, height: 800)
private let canvas = CGRect(origin: .zero, size: imageSize)

/// 文字の大きさの代わり。1 文字の幅を大きさの半分とみなす
private let measure: ImageTextMeasure = { text, fontSize in
    let lines = ImageEditRules.textLines(text)
    let longest = lines.map(\.count).max() ?? 0
    return CGSize(
        width: CGFloat(longest) * fontSize / 2,
        height: CGFloat(lines.count) * ImageEditRules.textLineHeight(fontSize: fontSize)
    )
}

private func annotation(_ tool: ImageTool, _ points: [CGPoint], lineWidth: CGFloat = 4, text: String = "", fontSize: CGFloat = 40) -> ImageAnnotation {
    ImageAnnotation(stroke: ImageStroke(
        tool: tool,
        points: points,
        lineWidth: lineWidth,
        text: text,
        fontSize: fontSize,
        stampNumber: tool == .stamp ? 1 : nil,
        stampDiameter: tool == .stamp ? 40 : nil
    ))
}

private func hit(_ point: CGPoint, in annotations: [ImageAnnotation], crop: CGRect? = nil, minDistance: CGFloat = 6) -> UUID? {
    ImageEditRules.annotation(
        at: point,
        in: ImageEditContent(annotations: annotations, crop: crop),
        imageSize: imageSize,
        minDistance: minDistance,
        textSize: measure
    )?.id
}

private func close(_ a: CGPoint?, _ b: CGPoint, within limit: CGFloat = 0.001) -> Bool {
    guard let a else { return false }
    return abs(a.x - b.x) <= limit && abs(a.y - b.y) <= limit
}

func runImageSelectionTests(_ t: TestHarness) {
    print("ImageSelection（置いた注釈の当たり判定・移動・変形）:")
    runHitTests(t)
    runMoveTests(t)
    runResizeTests(t)
    runDragTests(t)
}

// MARK: - 当たり判定

private func runHitTests(_ t: TestHarness) {
    t.run("線は近くを押したときに当たり、離れると当たらない") { t in
        let pen = annotation(.pen, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)])
        let arrow = annotation(.arrow, [CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 500)])
        t.expect(hit(CGPoint(x: 200, y: 105), in: [pen]) == pen.id, "線から 5px は当たる")
        t.expect(hit(CGPoint(x: 200, y: 108), in: [pen]) == nil, "線から 8px は当たらない")
        t.expect(hit(CGPoint(x: 200, y: 108), in: [pen], minDistance: 10) == pen.id, "当たりの幅の下限を広げると当たる")
        t.expect(hit(CGPoint(x: 200, y: 400), in: [arrow]) == arrow.id, "斜めの軸に当たる")
        t.expect(hit(CGPoint(x: 290, y: 310), in: [arrow]) == nil, "囲む矩形の角では当たらない")
    }

    t.run("太い線と矢印の頭は、描いた面のどこでも当たる") { t in
        let marker = annotation(.highlighter, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)], lineWidth: 20)
        t.expect(hit(CGPoint(x: 200, y: 130), in: [marker]) == marker.id, "ハイライターは 3.5 倍の幅で当たる")
        let arrow = annotation(.arrow, [CGPoint(x: 100, y: 400), CGPoint(x: 600, y: 400)], lineWidth: 40)
        t.expect(hit(CGPoint(x: 450, y: 440), in: [arrow]) == arrow.id, "頭の中ほどに当たる")
    }

    t.run("点を打っただけのペンにも当たる") { t in
        let dot = annotation(.pen, [CGPoint(x: 50, y: 50)])
        t.expect(hit(CGPoint(x: 53, y: 53), in: [dot]) == dot.id, "1 点だけの線に当たる")
    }

    t.run("四角と丸は枠の近くだけが当たり、中を押すと中の注釈を選ぶ") { t in
        let inner = annotation(.pen, [CGPoint(x: 180, y: 200), CGPoint(x: 220, y: 200)])
        for tool in [ImageTool.rectangle, .ellipse] {
            let shape = annotation(tool, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300)])
            t.expect(hit(CGPoint(x: 200, y: 102), in: [shape]) == shape.id, "\(tool) の上の枠に当たる")
            t.expect(hit(CGPoint(x: 200, y: 160), in: [shape]) == nil, "\(tool) の中には当たらない")
            t.expect(hit(CGPoint(x: 200, y: 201), in: [inner, shape]) == inner.id, "\(tool) の中にある線を選ぶ")
        }
        let ellipse = annotation(.ellipse, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300)])
        t.expect(hit(CGPoint(x: 101, y: 101), in: [ellipse]) == nil, "丸の外側の角には当たらない")
    }

    t.run("テキストは文字の範囲、番号は丸の中に当たる") { t in
        // 4 文字 × 20 = 幅 80、2 行 × 50 = 高さ 100
        let text = annotation(.text, [CGPoint(x: 100, y: 100)], text: "abcd\nab")
        t.expect(hit(CGPoint(x: 175, y: 195), in: [text]) == text.id, "2 行目の右の余白も範囲のうち")
        t.expect(hit(CGPoint(x: 185, y: 120), in: [text]) == nil, "範囲の外")
        let stamp = annotation(.stamp, [CGPoint(x: 400, y: 400)])
        t.expect(hit(CGPoint(x: 418, y: 400), in: [stamp]) == stamp.id, "丸の中")
        t.expect(hit(CGPoint(x: 417, y: 417), in: [stamp]) == nil, "丸の外の角")
    }

    t.run("重なっていれば、後から置いたものを選ぶ") { t in
        let first = annotation(.stamp, [CGPoint(x: 200, y: 200)])
        let second = annotation(.stamp, [CGPoint(x: 210, y: 200)])
        t.expect(hit(CGPoint(x: 205, y: 200), in: [first, second]) == second.id, "手前を選ぶ")
        t.expect(hit(CGPoint(x: 183, y: 200), in: [first, second]) == first.id, "はみ出たところは後ろを選べる")
    }

    t.run("黒塗りとモザイクは選ばれず、下に隠れた注釈も選ばれない") { t in
        for tool in [ImageTool.redaction, .mosaic] {
            let cover = annotation(tool, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300)])
            let line = annotation(.pen, [CGPoint(x: 50, y: 200), CGPoint(x: 350, y: 200)])
            t.expect(hit(CGPoint(x: 200, y: 120), in: [cover]) == nil, "\(tool) は選ばれない")
            t.expect(hit(CGPoint(x: 100, y: 200), in: [cover]) == nil, "\(tool) の縁も選ばれない")
            t.expect(hit(CGPoint(x: 200, y: 200), in: [line, cover]) == nil, "\(tool) に隠れた線は選ばれない")
            t.expect(hit(CGPoint(x: 70, y: 200), in: [line, cover]) == line.id, "\(tool) からはみ出た線は選べる")
            t.expect(hit(CGPoint(x: 200, y: 200), in: [cover, line]) == line.id, "\(tool) の上に引いた線は選べる")
        }
    }

    t.run("切り抜きの外にある注釈は選べない") { t in
        let crop = CGRect(x: 200, y: 200, width: 300, height: 300)
        let outside = annotation(.pen, [CGPoint(x: 100, y: 196), CGPoint(x: 600, y: 196)])
        t.expect(hit(CGPoint(x: 300, y: 196), in: [outside], crop: crop) == nil, "範囲の外を押しても選ばれない")
        t.expect(hit(CGPoint(x: 300, y: 201), in: [outside], crop: crop) == nil, "近くを押しても、見えていない線は選ばれない")
        t.expect(hit(CGPoint(x: 300, y: 201), in: [outside]) == outside.id, "切り抜く前なら選べる")
    }
}

// MARK: - 移動

private func moved(_ annotation: ImageAnnotation, _ dx: CGFloat, _ dy: CGFloat, in bounds: CGRect = canvas) -> ImageStroke {
    ImageEditRules.moved(annotation.stroke, by: CGVector(dx: dx, dy: dy), in: bounds, textSize: measure)
}

private func runMoveTests(_ t: TestHarness) {
    t.run("動かすと全部の点が同じだけずれ、ほかの値は変わらない") { t in
        let original = ImageStroke(
            tool: .text, points: [CGPoint(x: 100, y: 100)], lineWidth: 5,
            color: StrokeColor.choices[3].color, text: "メモ", fontSize: 77
        )
        let result = ImageEditRules.moved(original, by: CGVector(dx: 30, dy: -20), in: canvas, textSize: measure)
        t.expect(result == original.with(points: [CGPoint(x: 130, y: 80)]), "位置だけが変わる")
        t.expect(result.fontSize == 77, "文字の大きさを線の太さから決め直さない")

        let pen = annotation(.pen, [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 30), CGPoint(x: 90, y: 10)])
        t.expect(moved(pen, 5, 7).points == [CGPoint(x: 15, y: 17), CGPoint(x: 65, y: 37), CGPoint(x: 95, y: 17)], "線は全部の点がずれる")
    }

    t.run("どの道具も、画像の外へ完全には出せない") { t in
        let span = [CGPoint(x: 400, y: 300), CGPoint(x: 500, y: 400)]
        let items = [
            annotation(.pen, span), annotation(.highlighter, span), annotation(.arrow, span),
            annotation(.rectangle, span), annotation(.ellipse, span),
            annotation(.text, [CGPoint(x: 400, y: 300)], text: "abcd"), annotation(.stamp, [CGPoint(x: 400, y: 300)]),
        ]
        for item in items {
            for (dx, dy) in [(-5000.0, 0.0), (5000, 0), (0, -5000), (0, 5000), (5000, 5000), (-5000, 5000), (5000, -5000), (-5000, -5000)] {
                let result = moved(item, dx, dy)
                // 残っていれば、画像の中のどこかを押して選び直せる
                let grid = stride(from: 1.0, to: 1000, by: 3).lazy.flatMap { x in
                    stride(from: 1.0, to: 800, by: 3).lazy.map { CGPoint(x: x, y: $0) }
                }
                let edge = grid.filter { $0.x < 40 || $0.x > 960 || $0.y < 40 || $0.y > 760 }
                let placed = ImageAnnotation(stroke: result)
                t.expect(edge.contains { hit($0, in: [placed]) != nil }, "\(item.stroke.tool) を (\(dx), \(dy)) 動かしても選び直せる")
            }
        }
    }

    t.run("端に当たっても、端に沿っては動かせる") { t in
        let box = annotation(.rectangle, [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)])
        let result = moved(box, -5000, 50)
        t.expect(result.rect?.minY == 150, "縦は動かした分だけ動く")
        t.expect((result.rect?.maxX ?? 0) > 0 && (result.rect?.minX ?? 0) < 0, "横は一部が残るところで止まる")
    }

    t.run("切り抜きからはみ出している注釈は、触っただけでは動かない") { t in
        let crop = CGRect(x: 200, y: 200, width: 300, height: 300)
        let long = annotation(.pen, [CGPoint(x: 0, y: 202), CGPoint(x: 202, y: 202)])
        t.expect(moved(long, 0, 0, in: crop) == long.stroke, "動かす量が 0 なら位置も変わらない")
        t.expect(moved(long, 10, 0, in: crop).points[0].x == 10, "中へは動かせる")
        t.expect(moved(long, -10, 0, in: crop).points[0].x == 0, "これ以上は外へ動かせない")
    }

    t.run("切り抜きを囲む大きな枠も、見えなくなるところまでは動かせない") { t in
        let crop = CGRect(x: 400, y: 300, width: 200, height: 200)
        let frame = annotation(.rectangle, [CGPoint(x: 420, y: 0), CGPoint(x: 980, y: 780)])
        let result = moved(frame, -100, 0, in: crop)
        let left = result.rect?.minX ?? 0
        t.expect(left >= 400 - 2 && left < 401, "左の枠が範囲の端で止まる（\(left)）")
    }
}

// MARK: - 変形

private func resized(_ annotation: ImageAnnotation, _ handle: ImageHandle, to point: CGPoint, in bounds: CGRect = canvas) -> ImageStroke {
    ImageEditRules.resized(
        annotation.stroke, dragging: handle, to: point, in: bounds, imageSize: imageSize, textSize: measure
    )
}

private func runResizeTests(_ t: TestHarness) {
    t.run("形を変えられる道具だけに、つまみが出る") { t in
        let span = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)]
        let count = { (item: ImageAnnotation) in ImageEditRules.handles(of: item.stroke, textSize: measure).count }
        t.expect(count(annotation(.arrow, span)) == 2, "矢印は両端")
        t.expect(count(annotation(.rectangle, span)) == 4 && count(annotation(.ellipse, span)) == 4, "四角と丸は四隅")
        t.expect(count(annotation(.text, [.zero], text: "a")) == 4, "テキストは四隅")
        for tool in [ImageTool.pen, .highlighter, .stamp, .redaction, .mosaic] {
            t.expect(count(annotation(tool, span)) == 0, "\(tool) には出ない")
        }
    }

    t.run("矢印は、つかんだ端だけが動く") { t in
        let arrow = annotation(.arrow, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200)])
        t.expect(resized(arrow, .start, to: CGPoint(x: 50, y: 60)).points == [CGPoint(x: 50, y: 60), CGPoint(x: 300, y: 200)], "始点")
        t.expect(resized(arrow, .end, to: CGPoint(x: 400, y: 60)).points == [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 60)], "終点")
    }

    t.run("四角は反対の角を固定し、引く向きを逆にしても壊れない") { t in
        // 右下から左上へ引いた四角でも、つまみの名前は見た目どおり
        let box = annotation(.rectangle, [CGPoint(x: 300, y: 300), CGPoint(x: 100, y: 200)])
        t.expect(resized(box, .topLeft, to: CGPoint(x: 50, y: 60)).rect == CGRect(x: 50, y: 60, width: 250, height: 240), "左上を広げる")
        t.expect(resized(box, .bottomRight, to: CGPoint(x: 40, y: 150)).rect == CGRect(x: 40, y: 150, width: 60, height: 50), "反対の角を越えると裏返る")
    }

    t.run("誤クリック扱いになる小ささにはできない") { t in
        let span = [CGPoint(x: 1234.567, y: 100.1), CGPoint(x: 1300.3, y: 200.7)].map { CGPoint(x: $0.x / 2, y: $0.y) }
        for tool in [ImageTool.rectangle, .ellipse, .arrow] {
            let shape = annotation(tool, span)
            for point in ImageEditRules.handles(of: shape.stroke, textSize: measure) {
                for target in ImageEditRules.handles(of: shape.stroke, textSize: measure) where target != point {
                    for offset in [CGFloat(0), 1, -1, 3.9, -3.9] {
                        let result = resized(shape, point.handle, to: CGPoint(x: target.point.x + offset, y: target.point.y + offset))
                        t.expect(ImageEditRules.isDrawable(result), "\(tool) の \(point.handle) を \(target.handle) の近くへ寄せても残る")
                    }
                }
            }
        }
        let arrow = annotation(.arrow, span)
        let shortest = resized(arrow, .end, to: span[0])
        t.expect(ImageEditRules.arrowGeometry(from: shortest.points[0], to: shortest.points[1], lineWidth: 4) != nil, "いちばん短い矢印も描ける")
    }

    t.run("つまみは範囲の外へ出せないが、もともと外にあるものは跳ねない") { t in
        let box = annotation(.rectangle, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300)])
        t.expect(resized(box, .bottomRight, to: CGPoint(x: 5000, y: 5000)).rect?.maxX == 1000, "画像の端で止まる")

        let crop = CGRect(x: 200, y: 200, width: 400, height: 400)
        t.expect(resized(box, .topLeft, to: CGPoint(x: 100, y: 100), in: crop).rect == box.stroke.rect, "切り抜きの外の角は、つかんだだけでは動かない")
        t.expect(resized(box, .topLeft, to: CGPoint(x: 250, y: 150), in: crop).rect == CGRect(x: 250, y: 150, width: 50, height: 150), "中へは縮められる")
    }

    t.run("テキストは四隅で大きさが変わり、反対の角は動かない") { t in
        // 幅 80、高さ 50
        let text = annotation(.text, [CGPoint(x: 400, y: 300)], text: "abcd")
        let grown = resized(text, .bottomRight, to: CGPoint(x: 560, y: 400))
        t.expect(grown.fontSize == 80 && grown.points == [CGPoint(x: 400, y: 300)], "右下で 2 倍にしても左上は動かない")

        let upward = resized(text, .topLeft, to: CGPoint(x: 320, y: 250))
        t.expect(upward.fontSize == 80 && close(upward.points.first, CGPoint(x: 320, y: 250)), "左上で 2 倍にすると右下が残る")

        t.expect(resized(text, .bottomRight, to: CGPoint(x: 0, y: 0)).fontSize == ImageEditRules.minFontSize, "下限で止まる")
        t.expect(resized(text, .bottomRight, to: CGPoint(x: 9000, y: 9000)).fontSize == 400, "上限（短辺の半分）で止まる")
        t.expect(resized(text, .bottomRight, to: CGPoint(x: 480.1, y: 350)) == text.stroke, "1px に満たない動きでは変わらない")
        t.expect(resized(text, .bottomRight, to: CGPoint(x: 560, y: 400)).text == "abcd", "中身は変わらない")
    }

    t.run("文字を縮めても、範囲から消えない") { t in
        let crop = CGRect(x: 200, y: 200, width: 300, height: 300)
        let text = annotation(.text, [CGPoint(x: 150, y: 250)], text: "abcdef")
        let shrunk = resized(text, .bottomRight, to: CGPoint(x: 150, y: 250), in: crop)
        t.expect(shrunk.fontSize == ImageEditRules.minFontSize, "下限まで縮む")
        let frame = ImageEditRules.frame(of: shrunk, textSize: measure) ?? .zero
        t.expect(frame.intersects(crop), "一部が範囲に残る")
    }
}

// MARK: - ドラッグ

private func runDragTests(_ t: TestHarness) {
    let box = annotation(.rectangle, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300)])
    let stamp = annotation(.stamp, [CGPoint(x: 100, y: 200)])
    let content = ImageEditContent(annotations: [box, stamp])
    let begin = { (point: CGPoint, selected: UUID?, scale: CGFloat) in
        ImageSelectionDrag(
            at: point, selectedID: selected, content: content,
            imageSize: imageSize, pixelsPerPoint: scale, textSize: measure
        )
    }
    let applied = { (drag: ImageSelectionDrag) in drag.applied(to: content, imageSize: imageSize, textSize: measure) }

    t.run("押しただけや、わずかな手の揺れでは動かない") { t in
        let drag = begin(CGPoint(x: 200, y: 100), nil, 1)
        t.expect(drag.targetID == box.id, "押した注釈が対象になる")
        t.expect(applied(drag) == nil, "押しただけでは変わらない")
        t.expect(applied(drag.moved(to: CGPoint(x: 202, y: 101))) == nil, "3pt に満たない揺れでは変わらない")
        t.expect(applied(begin(CGPoint(x: 200, y: 100), nil, 2).moved(to: CGPoint(x: 205, y: 100))) == nil, "縮小表示なら、その分だけ遊びも広い")
    }

    t.run("ドラッグした分だけ動き、元の近くへ戻しても押しただけには戻らない") { t in
        let drag = begin(CGPoint(x: 200, y: 100), nil, 1).moved(to: CGPoint(x: 240, y: 130))
        t.expect(applied(drag)?.strokes.first?.rect == CGRect(x: 140, y: 130, width: 200, height: 200), "移動量だけ動く")
        t.expect(applied(drag)?.strokes.last == stamp.stroke, "ほかの注釈は動かない")
        let back = drag.moved(to: CGPoint(x: 201, y: 100))
        t.expect(applied(back)?.strokes.first?.rect?.minX == 101, "1px だけの移動もできる")
    }

    t.run("何もないところを押すと対象が無い") { t in
        let drag = begin(CGPoint(x: 700, y: 700), box.id, 1)
        t.expect(drag.targetID == nil, "対象が無い")
        t.expect(applied(drag.moved(to: CGPoint(x: 750, y: 700))) == nil, "ドラッグしても何も変わらない")
    }

    t.run("選んでいる注釈のつまみは、重なった別の注釈より優先する") { t in
        let corner = CGPoint(x: 104, y: 104)
        let drag = begin(corner, box.id, 1).moved(to: CGPoint(x: 154, y: 124))
        t.expect(applied(drag)?.strokes.first?.rect == CGRect(x: 150, y: 120, width: 150, height: 180), "中心を外して押しても、跳ねずに移動量だけ変わる")
        let unselected = begin(corner, nil, 1).moved(to: CGPoint(x: 154, y: 124))
        t.expect(applied(unselected)?.strokes.first?.rect?.size == CGSize(width: 200, height: 200), "選んでいなければ、角を押しても全体が動く")
        t.expect(begin(CGPoint(x: 100, y: 200), box.id, 1).targetID == stamp.id, "つまみでないところは、手前の注釈を選ぶ")
    }

    t.run("ドラッグの途中で設定が変わっても、変えた設定は残る") { t in
        let drag = begin(CGPoint(x: 200, y: 100), nil, 1).moved(to: CGPoint(x: 210, y: 100))
        let green = StrokeColor.choices[2].color
        let recolored = try t.require(content.recoloring(box.id, to: green), "色を変えられる")
        let result = drag.applied(to: recolored, imageSize: imageSize, textSize: measure)
        t.expect(result?.strokes.first?.color == green && result?.strokes.first?.rect?.minX == 110, "色も移動も反映する")
        let removed = try t.require(content.removing(box.id), "消せる")
        t.expect(drag.applied(to: removed, imageSize: imageSize, textSize: measure) == nil, "消えた注釈は動かさない")
    }
}
