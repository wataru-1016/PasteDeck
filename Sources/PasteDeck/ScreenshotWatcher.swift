import AppKit
import ImageIO
import PasteCore

final class ScreenshotWatcher {
    enum State: Equatable {
        case disabled
        case watching(URL)
        case targetIsNotFile(String)
        case folderMissing(URL)
        case permissionDenied(URL)
    }

    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    private var source: DispatchSourceFileSystemObject?
    private var seen: Set<String> = []
    private var pending: Set<String> = []
    private var generation = 0
    private var pauseEpoch = 0
    private(set) var state: State = .disabled

    init(store: HistoryStore, monitor: ClipboardMonitor) {
        self.store = store
        self.monitor = monitor
    }

    deinit {
        source?.cancel()
    }

    func refresh() {
        guard ScreenshotPreferences.screenshotCaptureEnabled else { stop(); return }
        CFPreferencesAppSynchronize("com.apple.screencapture" as CFString)
        let defaults = UserDefaults(suiteName: "com.apple.screencapture")
        let target = ScreenshotRules.screenshotTarget(
            screenshot: defaults?.string(forKey: "target-screenshot"),
            fallback: defaults?.string(forKey: "target")
        )
        guard ScreenshotRules.isFileTarget(target) else {
            stop(); state = .targetIsNotFile(target ?? ""); return
        }
        let folder = ScreenshotRules.location(defaults?.string(forKey: "location"))
        if state == .watching(folder) { return }
        stop()
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else {
            state = (errno == EPERM || errno == EACCES) ? .permissionDenied(folder) : .folderMissing(folder)
            return
        }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            close(fd); state = .folderMissing(folder); return
        }
        guard let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            close(fd); state = .permissionDenied(folder); return
        }
        seen = Set(existing.compactMap(identity))
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        watcher.setEventHandler { [weak self] in self?.scan(folder) }
        watcher.setCancelHandler { close(fd) }
        source = watcher
        state = .watching(folder)
        watcher.resume()
        scan(folder)
    }

    func pauseChanged(wasPaused: Bool) {
        if monitor.isPaused {
            pauseEpoch += 1
            seen.formUnion(pending)
            pending.removeAll()
        }
        if case .watching(let folder) = state { scan(folder, discard: wasPaused) }
    }

    func stop() {
        generation += 1
        source?.cancel()
        source = nil
        pending.removeAll()
        seen.removeAll()
        state = .disabled
    }

    private func identity(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let inode = attrs[.systemFileNumber] as? UInt64 else { return nil }
        return ScreenshotRules.key(path: url.path, inode: inode)
    }

    private func scan(_ folder: URL, discard: Bool = false) {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            stop(); state = .permissionDenied(folder); return
        }
        for url in urls where ScreenshotRules.isCandidate(url) {
            guard let key = identity(url), !seen.contains(key), !pending.contains(key) else { continue }
            if monitor.isPaused || discard { seen.insert(key); continue }
            pending.insert(key)
            waitForCompletion(url, key: key, previousSize: nil, stable: 0, attempts: 0, generation: generation)
        }
    }

    private func waitForCompletion(_ url: URL, key: String, previousSize: UInt64?, stable: Int, attempts: Int, generation: Int) {
        guard self.generation == generation, pending.contains(key) else { return }
        if monitor.isPaused { pending.remove(key); seen.insert(key); return }
        guard attempts < 120, identity(url) == key,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? UInt64 else { pending.remove(key); seen.insert(key); return }
        let count = size > 0 && size == previousSize ? stable + 1 : 0
        if count >= 2, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           CGImageSourceGetStatus(source) == .statusComplete {
            pending.remove(key)
            seen.insert(key)
            let name = "com.apple.metadata:kMDItemIsScreenCapture"
            let length = getxattr(url.path, name, nil, 0, 0, 0)
            guard length > 0, length <= 1024 else { return }
            var bytes = [UInt8](repeating: 0, count: length)
            guard getxattr(url.path, name, &bytes, length, 0, 0) == length,
                  let value = try? PropertyListSerialization.propertyList(from: Data(bytes), options: [], format: nil),
                  (value as? Bool) == true else { return }
            let epoch = pauseEpoch
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let image = ImageNormalizer.normalize(url)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation, self.pauseEpoch == epoch, !self.monitor.isPaused,
                          self.identity(url) == key, let image else { return }
                    self.store.ingest(CapturedContent(flavors: [CaptureRules.pngType: image.data],
                                                      sourceAppName: "スクリーンショット",
                                                      imageSizeLabel: image.label,
                                                      searchHint: url.lastPathComponent))
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.waitForCompletion(url, key: key, previousSize: size, stable: count, attempts: attempts + 1, generation: generation)
        }
    }
}
