import SwiftUI

// ガラスの土台と、その上に載せる不透明の面。
//
// ガラスは窓の土台の 1 枚だけに使う。履歴や内容など読む部分は不透明の面に載せ、
// 背後の明るさで文字が埋もれないようにする。ガラスの上に別のガラスは重ねない
// （どちらが手前か分からなくなり、文字も読みにくくなる）

/// 窓の土台に敷くガラス。
/// 角の外へ出るガラスの影が窓の四隅に残らないよう、使う側で同じ形に切り抜く
@available(macOS 26.0, *)
struct GlassBase<S: Shape>: View {
    let shape: S
    /// ガラスに重ねる地の色。濃さは `PaletteColors.glassTintOpacity`
    let tint: Color

    var body: some View {
        Color.clear
            .glassEffect(.regular.tint(tint), in: shape)
    }
}

/// ガラスの土台の上で、読む部分をまとめて載せるほぼ不透明の面
struct ContentSurface: ViewModifier {
    let cornerRadius: CGFloat
    let fill: Color
    let stroke: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(fill))
            .clipShape(shape)
            .overlay(shape.stroke(stroke, lineWidth: 1).allowsHitTesting(false))
    }
}
