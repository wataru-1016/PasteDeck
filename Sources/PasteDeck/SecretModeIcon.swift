import AppKit
import SwiftUI

/// シークレットモードの印（帽子と眼鏡）。SF Symbols に同じ意味の記号が無いため、自前で描く。
/// 24 × 24 の升目で形を決め、与えられた枠に合わせて拡大・縮小する
struct SecretModeShape: Shape {
    private static let gridSize: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Self.gridSize
        let offsetX = rect.midX - Self.gridSize * scale / 2
        let offsetY = rect.midY - Self.gridSize * scale / 2
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
        }
        func circle(centerX: CGFloat, centerY: CGFloat, radius: CGFloat) -> CGRect {
            CGRect(
                x: offsetX + (centerX - radius) * scale,
                y: offsetY + (centerY - radius) * scale,
                width: radius * 2 * scale,
                height: radius * 2 * scale
            )
        }

        var path = Path()
        // 帽子の山
        path.move(to: point(6.6, 10.2))
        path.addLine(to: point(8.3, 4.6))
        path.addQuadCurve(to: point(9.6, 3.6), control: point(8.6, 3.6))
        path.addLine(to: point(14.4, 3.6))
        path.addQuadCurve(to: point(15.7, 4.6), control: point(15.4, 3.6))
        path.addLine(to: point(17.4, 10.2))
        path.closeSubpath()
        // 帽子のつば
        path.addRoundedRect(
            in: CGRect(x: offsetX + 2.5 * scale, y: offsetY + 10.9 * scale, width: 19 * scale, height: 1.9 * scale),
            cornerSize: CGSize(width: 0.95 * scale, height: 0.95 * scale)
        )
        // 眼鏡。外側と内側の円を重ね、偶奇の規則で塗って輪にする
        for centerX in [7.4, 16.6] as [CGFloat] {
            path.addEllipse(in: circle(centerX: centerX, centerY: 17.2, radius: 3.4))
            path.addEllipse(in: circle(centerX: centerX, centerY: 17.2, radius: 1.9))
        }
        // 眼鏡の橋。輪と大きく重ねると、偶奇の規則で重なった所が抜けてしまう
        path.addRect(CGRect(x: offsetX + 10.75 * scale, y: offsetY + 16.5 * scale, width: 2.5 * scale, height: 1.4 * scale))
        return path
    }
}

/// シークレットモードの印。色は周りの `foregroundStyle` に従う
struct SecretModeIcon: View {
    /// 一辺の長さ
    var size: CGFloat = 13

    var body: some View {
        SecretModeShape()
            .fill(style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension NSImage {
    /// メニューバー用のシークレットモードの印。テンプレート画像にして、明暗はシステムに任せる
    static func secretModeIcon(size: CGFloat = 18, accessibilityDescription: String) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(SecretModeShape().path(in: rect).cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}
