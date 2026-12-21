import AppKit
import PasteCore

/// NSPasteboard には変更通知 API がないため、changeCount をポーリングして
/// 新しいコピーを検出し HistoryStore へ取り込む。
final class ClipboardMonitor {
    private static let pollInterval: TimeInterval = 0.25

    private let store: HistoryStore
    private var timer: Timer?
    private var fastTimer: Timer?
    private var fastPollingDeadline: Date?
    private var doubleCopyDetector = DoubleCopyDetector()
    var canTriggerDoubleCopyEdit: (() -> Bool)?
    var onDoubleCopyDetected: ((UUID) -> Void)?
    var isDoubleCopyEditEnabled = false {
        didSet {
            if !isDoubleCopyEditEnabled {
                doubleCopyDetector.reset()
                stopFastPolling()
            }
        }
    }
    private var lastChangeCount = -1
    private var ignoredChangeCount: Int?
    private var excludedBundleIDs: Set<String> = []

    var isFinderImageImportEnabled = ScreenshotPreferences.finderImageImportEnabled
    var onPauseChanged: ((Bool) -> Void)?
    var isPaused = false { didSet { onPauseChanged?(oldValue) } }

    init(store: HistoryStore) {
        self.store = store
    }

    /// 取り込みから除外するアプリの集合を更新する
    func updateExcludedApps(_ apps: [ExcludedApp]) {
        excludedBundleIDs = ExcludedAppRules.bundleIDSet(from: apps)
    }

    /// 現在の `changeCount` を取り込み済みとして記録する。
    /// シークレットモード終了時に、モード中の最後のコピーを通常履歴へ再取り込みしないために使う
    func syncChangeCount() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    deinit {
        timer?.invalidate()
        fastTimer?.invalidate()
    }

    /// PasteService が自分で書き込んだ直後に呼び、その変更を履歴に再取り込みしない
    func ignoreNextChange() {
        ignoredChangeCount = NSPasteboard.general.changeCount
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        if changeCount == ignoredChangeCount { return }
        guard !isPaused else { return }
        let frontApp = NSWorkspace.shared.frontmostApplication
        if ExcludedAppRules.shouldExclude(
            bundleID: frontApp?.bundleIdentifier,
            excludedBundleIDs: excludedBundleIDs
        ) {
            return
        }
        guard let types = pasteboard.types, !types.isEmpty else { return }
        guard !CaptureRules.shouldSkip(types: types.map(\.rawValue)) else { return }

        var flavors: [String: Data] = [:]
        for type in CaptureRules.storedTextTypes {
            if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type)), !data.isEmpty {
                flavors[type] = data
            }
        }

        var imageSizeLabel: String?
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            flavors["public.png"] = png
            imageSizeLabel = Self.imageSizeLabel(from: png)
        } else if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty {
            // TIFF は巨大になりやすいので PNG へ変換して保存する
            if let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                flavors["public.png"] = png
                imageSizeLabel = "\(rep.pixelsWide) × \(rep.pixelsHigh)"
            }
        }

        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL])?.map(\.absoluteString) ?? []

        // メインスレッドで直列に処理し、取り込み順と一時停止・除外判定を保つ。
        if isFinderImageImportEnabled,
           let url = CaptureRules.singleImageFile(fileURLs.compactMap(URL.init(string:)).map {
               ($0 as NSURL).filePathURL ?? $0
           }),
           let image = ImageNormalizer.normalize(url),
           image.data.count + url.absoluteString.utf8.count <= CaptureRules.maxItemBytes {
            ingest(CapturedContent(
                flavors: [CaptureRules.pngType: image.data, "public.file-url": Data(url.absoluteString.utf8)],
                sourceAppName: frontApp?.localizedName,
                sourceAppBundleID: frontApp?.bundleIdentifier,
                imageSizeLabel: image.label,
                searchHint: url.lastPathComponent
            ))
            return
        }

        guard !flavors.isEmpty || !fileURLs.isEmpty else { return }

        ingest(CapturedContent(
            flavors: flavors,
            fileURLs: fileURLs,
            sourceAppName: frontApp?.localizedName,
            sourceAppBundleID: frontApp?.bundleIdentifier,
            imageSizeLabel: imageSizeLabel
        ))
    }

    private func ingest(_ content: CapturedContent) {
        let now = Date()
        let hash = CaptureRules.contentHash(flavors: content.flavors, fileURLs: content.fileURLs)
        store.ingest(content, at: now)
        guard isDoubleCopyEditEnabled else { return }
        let detected = doubleCopyDetector.record(contentHash: hash, at: now)
        startFastPolling(until: now.addingTimeInterval(0.55))
        guard detected, canTriggerDoubleCopyEdit?() ?? true,
              let item = store.items.first(where: { $0.contentHash == hash }) else { return }
        guard TextEditRules.canEdit(kind: item.kind, byteSize: item.byteSize)
            || ImageEditRules.canEdit(kind: item.kind, byteSize: item.byteSize) else { return }
        onDoubleCopyDetected?(item.id)
    }

    private func startFastPolling(until deadline: Date) {
        fastPollingDeadline = deadline
        guard fastTimer == nil else { return }
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isDoubleCopyEditEnabled, let deadline = self.fastPollingDeadline,
                  Date() < deadline else {
                self.stopFastPolling()
                return
            }
            self.poll()
        }
        RunLoop.main.add(timer, forMode: .common)
        fastTimer = timer
    }

    private func stopFastPolling() {
        fastTimer?.invalidate()
        fastTimer = nil
        fastPollingDeadline = nil
    }

    private static func imageSizeLabel(from data: Data) -> String? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        return "\(rep.pixelsWide) × \(rep.pixelsHigh)"
    }
}
