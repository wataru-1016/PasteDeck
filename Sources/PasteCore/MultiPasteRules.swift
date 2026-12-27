import Foundation

public enum MultiPastePlan: Equatable, Sendable {
    case single(UUID)
    case joinedText(ids: [UUID])
    case fileGroup(ids: [UUID])
    case sequential(ids: [UUID])
}

public enum MultiPasteRules {
    public static let textSeparator = "\n"
    public static let sequentialPasteInterval: TimeInterval = 0.30

    public static func toggled(_ id: UUID, in markedIDs: [UUID]) -> [UUID] {
        if markedIDs.contains(id) { return markedIDs.filter { $0 != id } }
        return markedIDs + [id]
    }

    public static func pruned(_ markedIDs: [UUID], existingIDs: Set<UUID>) -> [UUID] {
        markedIDs.filter { existingIDs.contains($0) }
    }

    public static func orderNumber(of id: UUID, in markedIDs: [UUID]) -> Int? {
        markedIDs.firstIndex(of: id).map { $0 + 1 }
    }

    /// `id` の項目をつかんだときに運ぶもの。Finder と同じで、選択中のものをつかめば選択をまとめて、
    /// 選んでいないものをつかめばそれだけを運ぶ
    public static func draggedIDs(grabbing id: UUID, in markedIDs: [UUID]) -> [UUID] {
        markedIDs.contains(id) ? markedIDs : [id]
    }

    public static func plan(for items: [ClipboardItem]) -> MultiPastePlan? {
        guard let first = items.first else { return nil }
        guard items.count > 1 else { return .single(first.id) }
        let ids = items.map(\.id)
        let textCount = items.filter { $0.kind == .text || $0.kind == .link }.count
        if textCount == items.count { return .joinedText(ids: ids) }
        if textCount == 0 { return .fileGroup(ids: ids) }
        return .sequential(ids: ids)
    }

    public static func joinTexts(_ texts: [String], separator: String = textSeparator) -> String {
        texts.joined(separator: separator)
    }

    public static func moveToFrontOrder(for ids: [UUID]) -> [UUID] {
        Array(ids.reversed())
    }

    public static func deduplicatedURLStrings(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0).inserted }
    }
}
