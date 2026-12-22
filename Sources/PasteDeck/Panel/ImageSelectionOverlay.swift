import PasteCore
import SwiftUI

/// 選んだ注釈に重ねる選択枠とつまみ。
///
/// 画面にだけ描く。大きさは表示ポイントで固定し、画像の縮小率に関わらず同じ大きさでつかめるようにする。
/// 画像の明るさに埋もれないよう、アクセントカラーの線を白で縁取る（ライトとダークで描き分けない）
struct ImageSelectionOverlay {
    private static let lineWidth: CGFloat = 1.5
    private static let haloWidth: CGFloat = 1
    private static let handleDiameter: CGFloat = 9
    /// つまみの無い注釈の枠を、中身から離す距離。線や番号の縁に枠が重ならないようにする
    private static let frameGap: CGFloat = 4

    let stroke: ImageStroke
    let fit: ImageEditRules.CanvasFit
    let cropRect: CGRect

    func draw(in context: GraphicsContext) {
        let handles = ImageEditRules.handles(of: stroke, textSize: ImageTextStyle.size)
        if let frame = frame(hasHandles: !handles.isEmpty) {
            Self.outline(Path(frame), in: context)
        }
        for handle in handles {
            Self.drawHandle(at: canvasPoint(handle.point), in: context)
        }
    }

    /// 枠の位置。矢印は両端のつまみだけで分かるので、囲みは出さない
    private func frame(hasHandles: Bool) -> CGRect? {
        guard stroke.tool != .arrow,
              let frame = ImageEditRules.frame(of: stroke, textSize: ImageTextStyle.size)
        else { return nil }
        let rect = ImageEditRules.rect(
            from: canvasPoint(CGPoint(x: frame.minX, y: frame.minY)),
            to: canvasPoint(CGPoint(x: frame.maxX, y: frame.maxY))
        )
        return hasHandles ? rect : rect.insetBy(dx: -Self.frameGap, dy: -Self.frameGap)
    }

    private static func outline(_ path: Path, in context: GraphicsContext) {
        context.stroke(path, with: .color(.white), lineWidth: lineWidth + haloWidth * 2)
        context.stroke(path, with: .color(.accentColor), lineWidth: lineWidth)
    }

    /// つまみ 1 つ。入力中の文字の欄でも同じものを出す
    static func drawHandle(at center: CGPoint, in context: GraphicsContext) {
        let radius = handleDiameter / 2
        let circle = Path(ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: handleDiameter, height: handleDiameter
        ))
        outline(circle, in: context)
        context.fill(circle, with: .color(.white))
        context.stroke(circle, with: .color(.accentColor), lineWidth: lineWidth)
    }

    private func canvasPoint(_ point: CGPoint) -> CGPoint {
        ImageEditRules.canvasPoint(fromImage: point, fit: fit, cropRect: cropRect)
    }
}
