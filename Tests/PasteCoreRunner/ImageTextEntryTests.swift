import CoreGraphics
import Foundation
import PasteCore

private let field = CGRect(x: 100, y: 100, width: 120, height: 40)
private let canvas = CGSize(width: 800, height: 500)
private let hint = CGSize(width: 180, height: 22)

private let imageSize = CGSize(width: 1000, height: 800)
private let imageBounds = CGRect(origin: .zero, size: imageSize)
private let measure: ImageTextMeasure = { text, fontSize in
    CGSize(width: CGFloat(text.count) * fontSize, height: fontSize)
}
private let text = ImageStroke(tool: .text, points: [CGPoint(x: 200, y: 200)], lineWidth: 4, text: "あいう", fontSize: 40)

private func grab(_ x: CGFloat, _ y: CGFloat, field: CGRect = field) -> ImageTextEntryGrab? {
    ImageEditRules.textEntryGrab(at: CGPoint(x: x, y: y), field: field)
}

private func hintRect(field: CGRect) -> CGRect {
    CGRect(origin: ImageEditRules.textEntryHintOrigin(hintSize: hint, field: field, canvasSize: canvas), size: hint)
}

private func dragged(_ handle: ImageHandle?, by delta: CGVector) -> ImageStroke? {
    ImageSelectionDrag(grabbing: handle, of: UUID(), at: CGPoint(x: 50, y: 50), pixelsPerPoint: 1)
        .moved(to: CGPoint(x: 50 + delta.dx, y: 50 + delta.dy))
        .applied(to: text, in: imageBounds, imageSize: imageSize, textSize: measure)
}

func runImageTextEntryTests(_ t: TestHarness) {
    t.run("入力中の欄は、枠をつかめて、中はつかめない") { t in
        t.expect(grab(160, 120) == nil, "欄の中は文字のカーソルを動かす場所")
        t.expect(grab(100, 120) == nil, "欄の端も中とみなす")
        t.expect(grab(160, 97) == .frame, "枠の線の上")
        t.expect(grab(160, 92) == .frame, "枠の少し外でもつかめる")
        t.expect(grab(160, 88) == nil, "離れたところは欄の外")
        t.expect(grab(94, 120) == .frame, "左の枠")
        t.expect(grab(227, 120) == .frame, "右の枠")
        t.expect(grab(160, 147) == .frame, "下の枠")
    }

    t.run("四隅では、枠よりつまみを優先する") { t in
        t.expect(grab(97, 97) == .corner(.topLeft), "左上")
        t.expect(grab(223, 97) == .corner(.topRight), "右上")
        t.expect(grab(97, 143) == .corner(.bottomLeft), "左下")
        t.expect(grab(223, 143) == .corner(.bottomRight), "右下")
        t.expect(grab(229, 149) == .corner(.bottomRight), "つまみの外側へ少しずれても")
        t.expect(grab(97, 97)?.handle == .topLeft && ImageTextEntryGrab.frame.handle == nil, "つまみのときだけ handle がある")
    }

    t.run("小さな欄でも、枠をつかめる場所が四辺に残る") { t in
        let small = CGRect(x: 100, y: 100, width: 14, height: 12)
        t.expect(grab(107, 97, field: small) == .frame, "上")
        t.expect(grab(107, 115, field: small) == .frame, "下")
        t.expect(grab(97, 106, field: small) == .frame, "左")
        t.expect(grab(117, 106, field: small) == .frame, "右")
        t.expect(grab(97, 97, field: small) == .corner(.topLeft), "つまみもつかめる")
    }

    t.run("キーの案内は、欄にもつまみにも重ならず、キャンバスに収まる") { t in
        let all = CGRect(origin: .zero, size: canvas)
        let handleRoom: CGFloat = 9
        for (label, field) in [
            ("中ほど", field),
            ("下端", CGRect(x: 100, y: 455, width: 120, height: 40)),
            ("右端", CGRect(x: 740, y: 100, width: 60, height: 40)),
            ("左へはみ出す", CGRect(x: -90, y: 100, width: 120, height: 40)),
            ("上へはみ出す", CGRect(x: 100, y: -30, width: 120, height: 40)),
            ("上へ大きくはみ出す", CGRect(x: 100, y: -300, width: 120, height: 310)),
            ("右下の角", CGRect(x: 740, y: 455, width: 60, height: 40)),
        ] {
            let rect = hintRect(field: field)
            t.expect(all.contains(rect), "\(label): キャンバスに収まる \(rect)")
            t.expect(!rect.intersects(field.insetBy(dx: -handleRoom, dy: -handleRoom)), "\(label): 欄とつまみに重ならない \(rect)")
        }
        let full = CGRect(x: 100, y: 0, width: 120, height: 500)
        t.expect(all.contains(hintRect(field: full)), "欄が高さを使い切っていても、キャンバスからは出ない")
    }

    t.run("⌘ と打たれた文字で、文字サイズを増減する") { t in
        let step = ImageEditRules.fontSizeStep
        func change(_ characters: String..., shift: Bool = false) -> CGFloat? {
            ImageEditRules.fontSizeStep(forKeyCharacters: characters, isShifted: shift)
        }
        t.expect(change("=") == step, "US の ⌘=")
        t.expect(change("+", "=", shift: true) == step, "US の ⇧⌘=")
        t.expect(change("+", ";", shift: true) == step, "JIS の ⇧⌘;")
        t.expect(change("+") == step, "テンキーの ⌘+")
        t.expect(change("-") == -step, "⌘-")
        t.expect(change("=", "-", shift: true) == nil, "JIS の ⇧⌘- では大きくも小さくもしない")
        t.expect(change("_", "-", shift: true) == nil, "US の ⇧⌘-")
        t.expect(change(";") == nil && change("^") == nil && change("a") == nil, "ほかの文字は受けない")
    }

    t.run("入力中の文字は、置いた文字と同じ規則で動き、大きさが変わる") { t in
        t.expect(dragged(nil, by: CGVector(dx: 30, dy: -20))?.points == [CGPoint(x: 230, y: 180)], "枠で動く")
        t.expect(dragged(nil, by: CGVector(dx: 30, dy: -20))?.fontSize == 40, "動かしても大きさは同じ")
        t.expect(dragged(nil, by: CGVector(dx: 1, dy: 1)) == nil, "わずかな揺れでは動かない")
        t.expect(dragged(.bottomRight, by: CGVector(dx: 120, dy: 40))?.fontSize == 80, "右下へ引くと大きくなる")
        t.expect(dragged(.bottomRight, by: CGVector(dx: 120, dy: 40))?.points == text.points, "左上は動かない")
        let grown = dragged(.topLeft, by: CGVector(dx: -120, dy: -40))
        t.expect(grown?.fontSize == 80 && grown?.points == [CGPoint(x: 80, y: 160)], "左上へ引くと、右下を残して大きくなる")
        let lost = dragged(nil, by: CGVector(dx: -5000, dy: -5000))
        let frame = lost.flatMap { ImageEditRules.frame(of: $0, textSize: measure) }
        t.expect(frame.map { $0.intersects(imageBounds) } == true, "範囲の外へ全部は出せない")
    }
}
