import CoreGraphics
import Foundation
import PasteCore

/// 文字の入力 1 回分。打っている中身は `ImageEditorModel.imageText` が持つ
struct ImageTextEntry: Equatable, Identifiable {
    /// 入力欄を使い回すかどうかを、位置ではなくこれで決める。
    /// 別の場所を押して入力を始め直したら、変換や取り消しの履歴ごと新しい欄に替える
    let id: UUID
    /// 文字の左上（画像座標）。打ち直しでは、下の `retyping` の位置といつも同じになる
    let origin: CGPoint
    /// 打ち直している注釈。nil なら新しく置く文字。
    /// 打ち直しの間に変えた色・大きさ・位置は、確定するまでここだけに持つ
    let retyping: ImageAnnotation?

    init(origin: CGPoint) {
        self.init(id: UUID(), origin: origin, retyping: nil)
    }

    init(retyping annotation: ImageAnnotation) {
        self.init(id: UUID(), origin: .zero, retyping: annotation)
    }

    private init(id: UUID, origin: CGPoint, retyping: ImageAnnotation?) {
        self.id = id
        self.origin = retyping?.stroke.points.first ?? origin
        self.retyping = retyping
    }

    /// 打ち直している文字の見た目を変える。識別子を引き継ぎ、打っている途中の入力欄を保つ
    func restyled(_ change: (ImageStroke) -> ImageStroke) -> ImageTextEntry {
        ImageTextEntry(id: id, origin: origin, retyping: retyping.map {
            ImageAnnotation(id: $0.id, stroke: change($0.stroke))
        })
    }

    /// 欄ごと動かす。識別子を引き継ぎ、打っている途中の入力欄を保つ
    func moved(to origin: CGPoint) -> ImageTextEntry {
        ImageTextEntry(id: id, origin: origin, retyping: retyping).restyled { $0.with(points: [origin]) }
    }
}

/// 入力欄の大きさの決め方。欄の表示と、つまみで大きさを変える計算の両方で使う
enum ImageTextEntryLayout {
    static let placeholder = "文字を入力"
    /// 欄の右端に空ける、文字の大きさに対する割合。次の 1 文字ぶんの余地を残し、
    /// 打つたびに欄が詰まって文字が欠けて見えないようにする
    private static let caretRoomRatio: CGFloat = 0.6

    /// 欄に見えている文字の大きさ。まだ打っていなければ、見本の文字の大きさになる
    static func textSize(of text: String, fontSize: CGFloat) -> CGSize {
        ImageTextStyle.size(of: text.isEmpty ? placeholder : text, fontSize: fontSize)
    }

    /// 欄の大きさ。文字の右に、次の 1 文字ぶんの余地を足す
    static func fieldSize(of text: String, fontSize: CGFloat) -> CGSize {
        let size = textSize(of: text, fontSize: fontSize)
        return CGSize(width: size.width + fontSize * caretRoomRatio, height: size.height)
    }
}

/// 入力欄の枠かつまみのドラッグ 1 回分。
/// 動く量と大きさは、置いた文字のドラッグ（`ImageSelectionDrag`）と同じ規則で決める
struct ImageTextEntryDrag: Equatable {
    /// ドラッグしている入力。途中で確定や取り消しをされたら、続きの動きを効かせないために使う
    let entryID: UUID

    private let drag: ImageSelectionDrag
    /// 押した時点の、文字の左上と大きさ。動かすたびに、ここからの移動量で求め直す
    private let origin: CGPoint
    private let fontSize: CGFloat

    init(grab: ImageTextEntryGrab, entry: ImageTextEntry, fontSize: CGFloat, at start: CGPoint, pixelsPerPoint: CGFloat) {
        self.init(
            entryID: entry.id,
            drag: ImageSelectionDrag(grabbing: grab.handle, of: entry.id, at: start, pixelsPerPoint: pixelsPerPoint),
            origin: entry.origin,
            fontSize: fontSize
        )
    }

    private init(entryID: UUID, drag: ImageSelectionDrag, origin: CGPoint, fontSize: CGFloat) {
        self.entryID = entryID
        self.drag = drag
        self.origin = origin
        self.fontSize = fontSize
    }

    func moved(to location: CGPoint) -> ImageTextEntryDrag {
        ImageTextEntryDrag(entryID: entryID, drag: drag.moved(to: location), origin: origin, fontSize: fontSize)
    }

    /// ドラッグした分を反映した、文字の左上と大きさ。押しただけのときは nil
    /// - Parameter currentFontSize: いまの大きさ。枠で動かしている間に ⌘+ などで変えた分を保つのに使う
    func applied(
        text: String,
        currentFontSize: CGFloat,
        in bounds: CGRect,
        imageSize: CGSize
    ) -> (origin: CGPoint, fontSize: CGFloat)? {
        let pressed = ImageStroke(
            tool: .text,
            points: [origin],
            lineWidth: 0,
            text: text,
            fontSize: drag.handle == nil ? currentFontSize : fontSize
        )
        // つまみは欄の角にあるので、文字ではなく欄の大きさで計算する。文字の大きさで計算すると、
        // 右の余地の分だけ、つまみがポインタより大きく動く
        guard let stroke = drag.applied(
            to: pressed,
            in: bounds,
            imageSize: imageSize,
            textSize: ImageTextEntryLayout.fieldSize
        ), let origin = stroke.points.first else { return nil }
        return (origin, stroke.fontSize)
    }
}
