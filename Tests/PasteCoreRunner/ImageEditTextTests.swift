import CoreGraphics
import Foundation
import PasteCore

func runImageEditTextTests(_ t: TestHarness) {
    print("ImageEditRules (文字):")

    t.run("書き込む文字は改行を残して整える") { t in
        t.expect(ImageEditRules.sanitizedText("  ここ  ") == "ここ", "1 行だけなら前後の空白を落とす")
        t.expect(ImageEditRules.sanitizedText("上\n下") == "上\n下", "改行は残す")
        t.expect(ImageEditRules.sanitizedText("\n \n上\n下\n　\n") == "上\n下", "前後の空行を落とす")
        t.expect(ImageEditRules.sanitizedText("上\n\n下") == "上\n\n下", "途中の空行は残す")
        t.expect(ImageEditRules.sanitizedText("上 　\t\n下  ") == "上\n下", "行の終わりの空白を落とす")
        t.expect(
            ImageEditRules.sanitizedText("  上\n    下") == "  上\n    下",
            "複数行では行頭の空白を残す（落とすと行どうしの並びが崩れる）"
        )
    }

    t.run("空白と改行だけの文字は空になる") { t in
        for blank in ["", " ", "\n\n", "　 \n\t\r\n "] {
            t.expect(ImageEditRules.sanitizedText(blank).isEmpty, "\(blank.debugDescription) は空")
        }
    }

    t.run("改行の種類に依らず同じ行に分かれる") { t in
        // CR+LF を 2 つの改行に数えると、貼り付けた文字が 1 行おきに空く
        for newline in ["\n", "\r\n", "\r", "\u{0B}", "\u{2028}", "\u{2029}"] {
            let text = "上\(newline)下"
            t.expect(ImageEditRules.textLines(text) == ["上", "下"], "\(newline.debugDescription) で 2 行に分かれる")
            t.expect(ImageEditRules.sanitizedText(text) == "上\n下", "\(newline.debugDescription) を LF に揃える")
        }
        t.expect(ImageEditRules.textLines("") == [""], "空でも 1 行ある")
        t.expect(ImageEditRules.textLines("上\n") == ["上", ""], "打ったばかりの改行も 1 行に数える")
    }

    t.run("書き込む文字は 1 行の文字数と行数の上限で切る") { t in
        let maxLength = ImageEditRules.maxTextLength
        let maxLines = ImageEditRules.maxTextLines
        t.expect(maxLength == 120 && maxLines == 10, "1 行 120 文字、10 行")

        let exact = String(repeating: "あ", count: maxLength)
        t.expect(ImageEditRules.sanitizedText(exact) == exact, "1 行の上限ちょうどは切らない")
        t.expect(ImageEditRules.sanitizedText(exact + "い") == exact, "1 行の上限を超えた分を切る")
        t.expect(
            ImageEditRules.sanitizedText("\(exact)い\n\(exact)い") == "\(exact)\n\(exact)",
            "文字数の上限は行ごとに数える"
        )

        let lines = (1...maxLines + 3).map(String.init)
        let limited = lines.prefix(maxLines).joined(separator: "\n")
        t.expect(ImageEditRules.sanitizedText(limited) == limited, "行数の上限ちょうどは切らない")
        t.expect(ImageEditRules.sanitizedText(lines.joined(separator: "\n")) == limited, "行数の上限を超えた分を切る")
        t.expect(
            ImageEditRules.sanitizedText("\n\n" + limited) == limited,
            "落とす空行は行数に数えない"
        )

        let blankAtLimit = "上" + String(repeating: "\n", count: maxLines) + "下"
        t.expect(ImageEditRules.sanitizedText(blankAtLimit) == "上", "切った結果の末尾の空行も落とす")
    }

    t.run("整えた文字をもう一度整えても変わらない") { t in
        // 確定するときと描くときの両方で整えるため、2 回目で変わると画面と保存がずれる
        let newlines = String(repeating: "\n", count: ImageEditRules.maxTextLines + 1)
        let farIndent = String(repeating: " ", count: ImageEditRules.maxTextLength + 10)
        for text in [
            "  ここ  ",
            "\n  上\n\n    下 \n",
            String(repeating: "あ い\r\n", count: 30),
            "  上\(newlines)下",
            "  上\n\(farIndent)下",
        ] {
            let once = ImageEditRules.sanitizedText(text)
            t.expect(ImageEditRules.sanitizedText(once) == once, "\(text.prefix(8).debugDescription)")
        }
    }

    t.run("貼り付ける文字は上限で切り、打ちかけの形は保つ") { t in
        t.expect(ImageEditRules.pastableText("  上\r\n下 \n") == "  上\n下 \n", "空白と末尾の改行は落とさない")
        t.expect(ImageEditRules.pastableText("ここ") == "ここ", "1 行はそのまま")

        let long = Array(repeating: String(repeating: "あ", count: 500), count: 500).joined(separator: "\n")
        let pasted = ImageEditRules.textLines(ImageEditRules.pastableText(long))
        t.expect(pasted.count == ImageEditRules.maxTextLines, "行数を上限で切る")
        t.expect(pasted.allSatisfy { $0.count == ImageEditRules.maxTextLength }, "1 行の文字数を上限で切る")
    }

    t.run("行送りは文字の大きさに比例する") { t in
        let small = ImageEditRules.textLineHeight(fontSize: 24)
        let large = ImageEditRules.textLineHeight(fontSize: 72)
        // 比例しないと、縮小して見せる画面と実寸で保存する画像で行の間隔が食い違う
        t.expect(abs(large - small * 3) < 0.0001, "3 倍の文字なら行送りも 3 倍")
        t.expect(small > 24, "行どうしが重ならない")
    }

    t.run("押した点は 1 行目の左端で縦の中央になる") { t in
        let pressed = CGPoint(x: 120, y: 80)
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        for fontSize in [6, 24, 67] as [CGFloat] {
            let origin = ImageEditRules.textOrigin(forPressedPoint: pressed, fontSize: fontSize, in: bounds)
            let lineHeight = ImageEditRules.textLineHeight(fontSize: fontSize)
            t.expect(origin.x == pressed.x, "\(fontSize)px: 左端は押した点")
            t.expect(abs(origin.y + lineHeight / 2 - pressed.y) < 0.0001, "\(fontSize)px: 行の中央が押した点")
        }
    }

    t.run("上下の端を押しても 1 行目は切れない") { t in
        // 切り抜いたあとは、画像の端ではなく切り抜きの端に合わせる
        let bounds = CGRect(x: 50, y: 100, width: 400, height: 200)
        let lineHeight = ImageEditRules.textLineHeight(fontSize: 40)
        let origin = { (y: CGFloat) in
            ImageEditRules.textOrigin(forPressedPoint: CGPoint(x: 60, y: y), fontSize: 40, in: bounds)
        }
        t.expect(origin(101) == CGPoint(x: 60, y: 100), "上端では、行の上を範囲の上端に揃える")
        t.expect(origin(299) == CGPoint(x: 60, y: 300 - lineHeight), "下端では、行の下を範囲の下端に揃える")

        let low = CGRect(x: 0, y: 100, width: 400, height: 20)
        let squeezed = ImageEditRules.textOrigin(forPressedPoint: CGPoint(x: 0, y: 118), fontSize: 40, in: low)
        t.expect(squeezed.y == 100, "1 行も収まらない範囲では上端に揃える")
    }

    t.run("改行だけの文字は描き込みとして残さない") { t in
        let blank = ImageStroke(tool: .text, points: [.zero], lineWidth: 6, text: "\n \n")
        let multiline = ImageStroke(tool: .text, points: [.zero], lineWidth: 6, text: "上\n下")
        t.expect(!ImageEditRules.isDrawable(blank), "空白と改行だけなら何も置かない")
        t.expect(ImageEditRules.isDrawable(multiline), "複数行の文字は残す")
    }
}
