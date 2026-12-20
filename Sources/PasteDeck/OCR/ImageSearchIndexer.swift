import Combine
import Foundation
import PasteCore

/// 未解析の画像アイテムをバックグラウンドで順次 OCR し、検索対象テキストを保存する。
///
/// `HistoryStore` の `$items` をメインスレッドで監視し、重いデコードと文字認識だけを
/// 低優先度の直列キューへ逃がす。1 件ずつ間を空けて処理するため、起動時や
/// 連続スクリーンショット時でも操作を邪魔しない
final class ImageSearchIndexer {
    private static let maxOCRPixelSize = 2048
    private static let startupDelay: TimeInterval = 1.0
    private static let batchInterval: TimeInterval = 0.15

    private let store: HistoryStore
    private let workQueue = DispatchQueue(label: "app.pastedeck.image-search-index", qos: .utility)

    private var isProcessing = false
    /// 画像データ欠損やデコード不能のものを記録し、無限リトライを防ぐ
    private var failedKeys = Set<String>()
    private var cancellable: AnyCancellable?
    private var pendingWork: DispatchWorkItem?
    private var hasReceivedInitialEmit = false

    init(store: HistoryStore) {
        self.store = store
    }

    deinit {
        cancellable?.cancel()
        pendingWork?.cancel()
    }

    func start() {
        guard cancellable == nil else { return }
        cancellable = store.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let delay: TimeInterval = self.hasReceivedInitialEmit ? 0 : Self.startupDelay
                self.hasReceivedInitialEmit = true
                self.scheduleNext(delay: delay)
            }
    }

    private func scheduleNext(delay: TimeInterval) {
        guard !isProcessing else { return }
        guard let target = store.items.first(where: {
            $0.kind == .image && $0.ocrText == nil && !failedKeys.contains(Self.key(for: $0))
        }) else {
            return
        }

        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingWork = nil
            self?.process(target)
        }
        pendingWork = work

        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func process(_ item: ClipboardItem) {
        guard !isProcessing else { return }
        isProcessing = true

        // flavorReader は Sendable のためバックグラウンドスレッドへ安全に渡せる
        let flavorReader = store.flavorReader
        let id = item.id
        let hash = item.contentHash
        let key = Self.key(for: item)

        workQueue.async { [weak self] in
            let flavors = flavorReader.loadFlavors(id: id)
            let data = flavors.flatMap { flavors in
                CaptureRules.imageTypes.compactMap { flavors[$0] }.first
            }
            guard let data,
                  let cgImage = ImageDownsampler.cgImage(from: data, maxPixelSize: Self.maxOCRPixelSize)
            else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.failedKeys.insert(key)
                    self.isProcessing = false
                    self.scheduleNext(delay: Self.batchInterval)
                }
                return
            }

            let text = TextRecognizer.recognizeForSearch(cgImage)
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.setOCRText(text, for: id, expectedContentHash: hash)
                self.isProcessing = false
                self.scheduleNext(delay: Self.batchInterval)
            }
        }
    }

    private static func key(for item: ClipboardItem) -> String {
        "\(item.id.uuidString):\(item.contentHash)"
    }
}
