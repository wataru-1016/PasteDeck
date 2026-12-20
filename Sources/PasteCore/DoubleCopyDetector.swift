import Foundation

public struct DoubleCopyDetector: Equatable, Sendable {
    public static let defaultMinInterval: TimeInterval = 0.08
    public static let defaultMaxInterval: TimeInterval = 0.50
    private let minInterval: TimeInterval
    private let maxInterval: TimeInterval
    private var lastHash: String?
    private var lastDate: Date?

    public init(minInterval: TimeInterval = defaultMinInterval, maxInterval: TimeInterval = defaultMaxInterval) {
        self.minInterval = minInterval
        self.maxInterval = maxInterval
    }
    public mutating func record(contentHash: String, at date: Date) -> Bool {
        if let lastDate, lastHash == contentHash {
            let elapsed = date.timeIntervalSince(lastDate)
            if elapsed >= minInterval && elapsed <= maxInterval {
                reset()
                return true
            }
        }
        lastHash = contentHash
        lastDate = date
        return false
    }
    public mutating func reset() { lastHash = nil; lastDate = nil }
}
