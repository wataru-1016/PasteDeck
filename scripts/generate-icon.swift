// PasteDeck のアプリアイコンを描画して PNG 出力するスクリプト
// 使い方: swift scripts/generate-icon.swift <出力パス.png> [--small]
// モチーフ: 書類ケースに重ねてしまったファイル（コピーをためておき、あとで取り出す）
// --small は 16・32 pt 用の簡略版。縮小するとつぶれる文字の行とラベルを省く
// .icns までまとめて作るときは scripts/build-icon.sh を使う
import AppKit

let arguments = CommandLine.arguments.dropFirst()
let isSmall = arguments.contains("--small")
let outputPath = arguments.first { !$0.hasPrefix("--") } ?? "icon_1024.png"

let canvasSize: CGFloat = 1024
guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
          data: nil,
          width: Int(canvasSize),
          height: Int(canvasSize),
          bitsPerComponent: 8,
          bytesPerRow: 0,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
else {
    fatalError("描画コンテキストの作成に失敗しました")
}

// 以降の座標は、左上を原点とする（y は下向き）
ctx.translateBy(x: 0, y: canvasSize)
ctx.scaleBy(x: 1, y: -1)

// MARK: 描画の部品

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    let components = [16, 8, 0].map { CGFloat((hex >> UInt32($0)) & 0xFF) / 255 }
    return CGColor(colorSpace: colorSpace, components: components + [alpha])!
}

struct Shadow {
    let offsetY: CGFloat // 下向きが正
    let blur: CGFloat
    let color: CGColor
}

let tileShadow = Shadow(offsetY: 12, blur: 28, color: color(0x000000, alpha: 0.28))
let softShadow = Shadow(offsetY: 14, blur: 32, color: color(0x14144A, alpha: 0.28))
let lipShadow = Shadow(offsetY: -8, blur: 26, color: color(0x14144A, alpha: 0.34))

func roundedPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawShadow(of path: CGPath, _ shadow: Shadow, base: CGColor) {
    ctx.saveGState()
    // 影のずれは座標の反転の影響を受けないので、符号を逆にして渡す
    ctx.setShadow(offset: CGSize(width: 0, height: -shadow.offsetY), blur: shadow.blur, color: shadow.color)
    ctx.addPath(path)
    ctx.setFillColor(base)
    ctx.fillPath()
    ctx.restoreGState()
}

/// path の範囲を、top から bottom への縦のグラデーションで塗る
func fillGradient(_ path: CGPath, from top: CGColor, to bottom: CGColor, endY: CGFloat? = nil) {
    let bounds = path.boundingBoxOfPath
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: bounds.minY),
        end: CGPoint(x: 0, y: endY ?? bounds.maxY),
        options: []
    )
    ctx.restoreGState()
}

func drawBar(_ rect: CGRect, _ fill: CGColor) {
    ctx.addPath(roundedPath(rect, rect.height / 2))
    ctx.setFillColor(fill)
    ctx.fillPath()
}

func drawFile(_ rect: CGRect, rotationDegrees: CGFloat = 0, top: CGColor, bottom: CGColor) {
    let pivot = CGPoint(x: 512, y: 860)
    let path = roundedPath(rect, 52)
    ctx.saveGState()
    ctx.translateBy(x: pivot.x, y: pivot.y)
    ctx.rotate(by: rotationDegrees * .pi / 180)
    ctx.translateBy(x: -pivot.x, y: -pivot.y)
    drawShadow(of: path, softShadow, base: bottom)
    fillGradient(path, from: top, to: bottom)
    ctx.restoreGState()
}

/// 書類ケースの前面。口の中央に、指を入れるくぼみがある
func makeCasePath() -> CGPath {
    let (left, right, top, bottom): (CGFloat, CGFloat, CGFloat, CGFloat) = (212, 812, 486, 828)
    let notchRadius: CGFloat = 90
    let notchHalfWidth: CGFloat = 80
    let notchEdgeY = top + 34
    let notchRise = (notchRadius * notchRadius - notchHalfWidth * notchHalfWidth).squareRoot()
    let notchAngle = atan2(notchRise, notchHalfWidth)

    let path = CGMutablePath()
    path.move(to: CGPoint(x: left, y: 600))
    path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: 384, y: top), radius: 44)
    path.addLine(to: CGPoint(x: 384, y: top))
    path.addCurve(
        to: CGPoint(x: 512 - notchHalfWidth, y: notchEdgeY),
        control1: CGPoint(x: 410, y: top),
        control2: CGPoint(x: 422, y: top + 14)
    )
    path.addArc(
        center: CGPoint(x: 512, y: notchEdgeY - notchRise),
        radius: notchRadius,
        startAngle: .pi - notchAngle,
        endAngle: notchAngle,
        clockwise: true
    )
    path.addCurve(
        to: CGPoint(x: 640, y: top),
        control1: CGPoint(x: 602, y: top + 14),
        control2: CGPoint(x: 614, y: top)
    )
    path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: 600), radius: 44)
    path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: 512, y: bottom), radius: 128)
    path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: 600), radius: 128)
    path.closeSubpath()
    return path
}

// MARK: 背景（macOS 標準の角丸スクエア + 青紫のグラデーション）

let accent = color(0x5B6BF0)
let tile = roundedPath(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
drawShadow(of: tile, tileShadow, base: color(0x4F5BEA))
fillGradient(tile, from: color(0x8C9AFF), to: color(0x4F5BEA))
fillGradient(tile, from: color(0xFFFFFF, alpha: 0.16), to: color(0xFFFFFF, alpha: 0), endY: 512)

ctx.addPath(tile)
ctx.clip()

// MARK: 重なったファイル

drawFile(
    CGRect(x: 330, y: 246, width: 316, height: 460),
    rotationDegrees: -13,
    top: color(0xFFB294),
    bottom: color(0xFF8A66)
)
drawFile(
    CGRect(x: 378, y: 246, width: 316, height: 460),
    rotationDegrees: 13,
    top: color(0xFFE08A),
    bottom: color(0xFFC244)
)
drawFile(CGRect(x: 350, y: 190, width: 324, height: 480), top: color(0xFFFFFF), bottom: color(0xEEF1FF))

if isSmall {
    drawBar(CGRect(x: 408, y: 270, width: 208, height: 84), accent)
} else {
    drawBar(CGRect(x: 400, y: 246, width: 138, height: 58), accent)
    drawBar(CGRect(x: 400, y: 342, width: 224, height: 38), color(0xD5DAF0))
    drawBar(CGRect(x: 400, y: 410, width: 224, height: 38), color(0xD5DAF0))
}

// MARK: 書類ケース

let casePath = makeCasePath()
let caseBottom = color(0x2B288C)
drawShadow(of: casePath, softShadow, base: caseBottom)
drawShadow(of: casePath, lipShadow, base: caseBottom)
fillGradient(casePath, from: color(0x4541C2), to: caseBottom)

// 縁の内側の細い光
let rim = casePath.copy(strokingWithWidth: 14, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
ctx.saveGState()
ctx.addPath(casePath)
ctx.clip()
fillGradient(rim, from: color(0xFFFFFF, alpha: 0.6), to: color(0xFFFFFF, alpha: 0), endY: 640)
ctx.restoreGState()

if !isSmall {
    drawBar(CGRect(x: 422, y: 706, width: 180, height: 40), color(0xFFFFFF, alpha: 0.5))
}

// MARK: 書き出し

guard let image = ctx.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else {
    fatalError("PNG 変換に失敗しました")
}
do {
    try png.write(to: URL(fileURLWithPath: outputPath))
    print("生成完了: \(outputPath)")
} catch {
    fatalError("書き込みに失敗しました: \(error)")
}
