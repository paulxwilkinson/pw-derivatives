import Foundation
import Combine

enum ItemState: Equatable { case waiting, working, done, flagged, failed }

final class QueueItem: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let recipeName: String
    @Published var state: ItemState = .waiting
    @Published var progress: Double = 0
    @Published var step: String = "Waiting"
    @Published var detail: String = ""
    @Published var warnings: [String] = []
    @Published var written: [String] = []
    let fromHotFolder: Bool

    init(url: URL, recipeName: String, fromHotFolder: Bool = false) {
        self.url = url; self.recipeName = recipeName; self.fromHotFolder = fromHotFolder
    }
}

final class JobQueue: ObservableObject {
    static let shared = JobQueue()
    @Published var items: [QueueItem] = []
    private let ops = OperationQueue()

    // While files are waiting or being processed, tell macOS this is user-requested work,
    // so it doesn't App Nap the app when it's in the background (which paused batches
    // until you clicked back on the window).
    private var activity: NSObjectProtocol?
    private var outstanding = 0          // touched on the main thread only

    private func workStarted(_ n: Int) {
        outstanding += n
        if activity == nil, outstanding > 0 {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "Processing derivatives")
        }
    }

    private func workFinished() {
        outstanding = max(0, outstanding - 1)
        if outstanding == 0, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    static let imageExtensions: Set<String> = ["psd", "psb", "tif", "tiff", "jpg", "jpeg", "png", "heic", "dng", "nef", "webp"]

    init() {
        ops.maxConcurrentOperationCount = AppSettings.shared.concurrency
        ops.qualityOfService = .userInitiated
    }

    /// Expands folders (off the main thread) and adds every image file found in one update.
    func add(_ urls: [URL], recipeName: String, fromHotFolder: Bool = false) {
        DispatchQueue.global(qos: .userInitiated).async {
            let files = JobQueue.expand(urls)
            DispatchQueue.main.async { self.enqueue(files, recipeName: recipeName, fromHotFolder: fromHotFolder) }
        }
    }

    static func expand(_ urls: [URL]) -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let e = fm.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let f as URL in e where imageExtensions.contains(f.pathExtension.lowercased()) { files.append(f) }
                }
            } else if imageExtensions.contains(u.pathExtension.lowercased()) {
                files.append(u)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    private func enqueue(_ files: [URL], recipeName: String, fromHotFolder: Bool) {
        let queued = Set(items.filter { $0.state == .waiting || $0.state == .working }.map { $0.url.path })
        var seen = Set<String>()
        let fresh = files.filter { !queued.contains($0.path) && seen.insert($0.path).inserted }
            .map { QueueItem(url: $0, recipeName: recipeName, fromHotFolder: fromHotFolder) }
        guard !fresh.isEmpty else { return }
        items.append(contentsOf: fresh)          // one change for the whole batch
        workStarted(fresh.count)
        fresh.forEach(schedule)
    }

    func isQueued(_ path: String) -> Bool {
        items.contains { $0.url.path == path && ($0.state == .waiting || $0.state == .working) }
    }

    private func schedule(_ item: QueueItem) {
        ops.maxConcurrentOperationCount = AppSettings.shared.concurrency
        ops.addOperation {
            guard let recipe = RecipeStore.shared.recipe(named: item.recipeName) else {
                DispatchQueue.main.async {
                    item.state = .failed; item.detail = "Recipe “\(item.recipeName)” not found"
                    self.workFinished()
                }
                return
            }
            DispatchQueue.main.async { item.state = .working; item.step = "Starting" }
            let p = Processor(recipe: recipe, dropbox: AppSettings.shared.dropboxRoot,
                              brandFolders: AppSettings.shared.brandFolders, jobFolders: AppSettings.shared.jobFolders)
            var lastSent = Date.distantPast
            let report = autoreleasepool {
                p.process(item.url) { frac, step in
                    // at most ~5 updates a second per file, to keep the list calm
                    let now = Date()
                    guard now.timeIntervalSince(lastSent) > 0.2 else { return }
                    lastSent = now
                    DispatchQueue.main.async { item.progress = frac; item.step = step }
                }
            }
            Log.write("\(item.url.path) → \(report.written.count) written" +
                      (report.error.map { "; ERROR \($0)" } ?? "") +
                      (report.warnings.isEmpty ? "" : "; " + report.warnings.joined(separator: " | ")))
            DispatchQueue.main.async {
                item.written = report.written
                item.warnings = report.warnings
                item.progress = 1
                if let e = report.error {
                    item.state = .failed; item.detail = e
                } else if !report.warnings.isEmpty {
                    item.state = .flagged; item.detail = "\(report.written.count) files · \(report.warnings.count) to check"
                } else {
                    item.state = .done; item.detail = "\(report.written.count) files written"
                }
                item.step = ""
                self.workFinished()
            }
        }
    }

    func clearFinished() { items.removeAll { $0.state == .done } }

    func retryFlagged() {
        let again = items.filter { $0.state == .failed || $0.state == .flagged }
        items.removeAll { $0.state == .failed || $0.state == .flagged }
        let byRecipe = Dictionary(grouping: again.filter { FileManager.default.fileExists(atPath: $0.url.path) }) { $0.recipeName }
        for (recipe, list) in byRecipe { enqueue(list.map { $0.url }, recipeName: recipe, fromHotFolder: false) }
    }

    var summary: String {
        let w = items.filter { $0.state == .waiting || $0.state == .working }.count
        let d = items.filter { $0.state == .done }.count
        let f = items.filter { $0.state == .flagged || $0.state == .failed }.count
        return "\(w) to do · \(d) done" + (f > 0 ? " · \(f) to check" : "")
    }
}
