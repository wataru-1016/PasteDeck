import Foundation

/// 画像編集の取り消し（⌘Z）とやり直し（⇧⌘Z）の履歴。1 手ごとに、それまでの内容を丸ごと控えておく。
///
/// 「何をどう変えたか」を 1 件ずつ記録して逆向きに当てる形より、戻し損ねが起きにくい。
/// 内容は値型で、配列は書き換えるまで中身を共有するため、点の多いペンの線があっても
/// 控えを積むだけでは重くならない
public struct ImageEditHistory: Equatable, Sendable {
    /// いまの内容。表示と保存はこれを見る
    public let current: ImageEditContent
    /// 取り消したときに戻る内容。後ろほど新しい
    private let past: [ImageEditContent]
    /// 取り消した内容。やり直すと戻る。後ろほど、次にやり直す手に近い
    private let future: [ImageEditContent]

    public init(_ initial: ImageEditContent = .empty) {
        self.init(current: initial, past: [], future: [])
    }

    private init(current: ImageEditContent, past: [ImageEditContent], future: [ImageEditContent]) {
        self.current = current
        self.past = past
        self.future = future
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    /// 1 手を記録した履歴を返す。内容が変わらない手は積まない（⌘Z が空振りしないように）。
    /// 取り消したあとに新しい手を加えたら、取り消した手はやり直せなくなる
    public func recording(_ next: ImageEditContent) -> ImageEditHistory {
        guard next != current else { return self }
        return ImageEditHistory(current: next, past: past + [current], future: [])
    }

    /// 最後の 1 手を取り消した履歴を返す。取り消す手がなければそのまま
    public func undone() -> ImageEditHistory {
        guard let previous = past.last else { return self }
        return ImageEditHistory(current: previous, past: Array(past.dropLast()), future: future + [current])
    }

    /// 最後に取り消した 1 手をやり直した履歴を返す。やり直す手がなければそのまま
    public func redone() -> ImageEditHistory {
        guard let next = future.last else { return self }
        return ImageEditHistory(current: next, past: past + [current], future: Array(future.dropLast()))
    }
}
