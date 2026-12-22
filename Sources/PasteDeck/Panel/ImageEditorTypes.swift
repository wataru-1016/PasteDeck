import AppKit
import PasteCore

// 画像編集（⌘E）の画面とモデル（`ImageEditorModel`）の間で受け渡す値

/// キャンバスでのドラッグの途中経過
struct ImageCanvasDrag: Equatable {
    /// 押した点（キャンバス座標）。同じドラッグの続きかどうかの判定に使う
    let canvasStart: CGPoint
    /// 押した点と、いまの点（画像座標）。画像の外も端へ寄せずに渡す
    let start: CGPoint
    let location: CGPoint
    /// 押したのが画像の上か
    let startsOnImage: Bool
    /// 押したのが、入力中の文字の枠かつまみなら、そのつかんだところ
    let textEntryGrab: ImageTextEntryGrab?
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
