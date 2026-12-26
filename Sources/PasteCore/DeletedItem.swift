import Foundation

/// 削除したアイテムの控え。⌘Z で戻すために、実データごとメモリ上にだけ持つ
public struct DeletedItem {
    public let item: ClipboardItem
    let index: Int
    let flavors: [String: Data]?
    /// シークレットモード中に消したものか
    let isTemporary: Bool
}
