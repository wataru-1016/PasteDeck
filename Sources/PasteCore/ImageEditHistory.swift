import Foundation

/// 画像編集の取り消し（⌘Z）の履歴。1 手ごとに、それまでの内容を丸ごと控えておく。
///
/// 「何をどう変えたか」を 1 件ずつ記録して逆向きに当てる形より、戻し損ねが起きにくい。
/// 内容は値型で、配列は書き換えるまで中身を共有するため、点の多いペンの線があっても
/// 控えを積むだけでは重くならない
public struct ImageEditHistory: Equatable, Sendable {
    /// いまの内容。表示と保存はこれを見る
    public let current: ImageEditContent
    /// 取り消したときに戻る内容。後ろほど新しい
    private let past: [ImageEditContent]

    public init(_ initial: ImageEditContent = .empty) {
        self.init(current: initial, past: [])
    }

    private init(current: ImageEditContent, past: [ImageEditContent]) {
        self.current = current
        self.past = past
    }

    public var canUndo: Bool { !past.isEmpty }

    /// 1 手を記録した履歴を返す。内容が変わらない手は積まない（⌘Z が空振りしないように）
    public func recording(_ next: ImageEditContent) -> ImageEditHistory {
        guard next != current else { return self }
        return ImageEditHistory(current: next, past: past + [current])
    }

    /// 最後の 1 手を取り消した履歴を返す。取り消す手がなければそのまま
    public func undone() -> ImageEditHistory {
        guard let previous = past.last else { return self }
        return ImageEditHistory(current: previous, past: Array(past.dropLast()))
    }
}
