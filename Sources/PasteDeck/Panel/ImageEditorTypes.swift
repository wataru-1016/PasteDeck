import AppKit
import PasteCore

// 画像編集（⌘E）の画面とモデル（`ImageEditorModel`）の間で受け渡す値

/// 文字の入力 1 回分。打っている中身は `ImageEditorModel.imageText` が持つ
struct ImageTextEntry: Equatable, Identifiable {
    /// 入力欄を使い回すかどうかを、位置ではなくこれで決める。
    /// 別の場所を押して入力を始め直したら、変換や取り消しの履歴ごと新しい欄に替える
    let id: UUID
    /// 文字の左上（画像座標）
    let origin: CGPoint
    /// 打ち直している注釈。nil なら新しく置く文字。
    /// 打ち直しの間に変えた色と大きさは、確定するまでここだけに持つ
    let retyping: ImageAnnotation?

    init(origin: CGPoint) {
        self.init(id: UUID(), origin: origin, retyping: nil)
    }

    init(retyping annotation: ImageAnnotation) {
        self.init(id: UUID(), origin: annotation.stroke.points.first ?? .zero, retyping: annotation)
    }

    private init(id: UUID, origin: CGPoint, retyping: ImageAnnotation?) {
        self.id = id
        self.origin = origin
        self.retyping = retyping
    }

    /// 色や大きさだけを変える。識別子を引き継ぎ、打っている途中の入力欄を保つ
    func restyled(_ stroke: ImageStroke) -> ImageTextEntry {
        guard let retyping else { return self }
        return ImageTextEntry(id: id, origin: origin, retyping: ImageAnnotation(id: retyping.id, stroke: stroke))
    }
}

/// キャンバスでのドラッグの途中経過
struct ImageCanvasDrag: Equatable {
    /// 押した点（キャンバス座標）。同じドラッグの続きかどうかの判定に使う
    let canvasStart: CGPoint
    /// 押した点と、いまの点（画像座標）。画像の外も端へ寄せずに渡す
    let start: CGPoint
    let location: CGPoint
    /// 押したのが画像の上か
    let startsOnImage: Bool
    /// 画像ピクセル ÷ 表示ポイント
    let pixelsPerPoint: CGFloat
    /// この動きが起きた時刻
    let time: Date
}

/// 選択モードで注釈を押したこと 1 回分。
///
/// SwiftUI のダブルクリックの判定は、2 回の間が離れていても成り立つ。別々の文字を続けて
/// 押しただけで打ち直しが始まらないよう、同じ注釈を続けて押したかどうかで決める
struct ImageAnnotationPress: Equatable {
    let id: UUID
    let time: Date
    let isDoubleClick: Bool

    init(id: UUID, time: Date, previous: ImageAnnotationPress?) {
        self.id = id
        self.time = time
        guard let previous, previous.id == id, !previous.isDoubleClick else {
            isDoubleClick = false
            return
        }
        isDoubleClick = time.timeIntervalSince(previous.time) <= NSEvent.doubleClickInterval
    }
}

/// 下段の設定を変えたときに効く先。
///
/// 数値の欄は、画面から外れるときにも打った値を確定する。「いま選んでいる注釈」に効かせると、
/// 別の注釈を押した直後に、前の注釈へ打った値が入ってしまうため、欄を出した時点の先を持たせる
enum ImageStyleTarget: Hashable {
    /// 次に描く注釈
    case nextStroke
    /// 置いてある注釈
    case annotation(UUID)
}

/// 下段に出す設定
struct ImageStyleSettings: Equatable {
    let target: ImageStyleTarget
    let tool: ImageTool
    let color: StrokeColor
    let weight: StrokeWeight
    let fontSize: CGFloat
}
