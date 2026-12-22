import Foundation
import CoreServices

// Watches a root folder (and everything beneath it) for image files arriving in any
// folder named like the recipe's temp folder (TIFFs_Temp). Files are queued once their
// size has stopped changing, so half-copied files are never picked up.

final class HotFolder: ObservableObject {
    static let shared = HotFolder()
    @Published var status = "Off"
    private var stream: FSEventStreamRef?
    private var pending: [String: (size: Int64, stableTicks: Int)] = [:]
    private var timer: Timer?
    private var folderName = "TIFFs_Temp"

    func restart() {
        stop()
        let s = AppSettings.shared
        guard s.hotFolderEnabled else { status = "Off"; return }
        guard let recipe = RecipeStore.shared.recipe(named: s.hotFolderRecipe) else { status = "No recipe"; return }
        folderName = recipe.tempFolderName
        let root = s.hotFolderRoot
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else {
            status = "Folder not found"; return
        }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info = info else { return }
            let me = Unmanaged<HotFolder>.fromOpaque(info).takeUnretainedValue()
            let arr = unsafeBitCast(paths, to: NSArray.self)
            var list: [String] = []
            for i in 0..<count { if let p = arr[i] as? String { list.append(p) } }
            me.saw(list)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        stream = FSEventStreamCreate(nil, cb, &ctx, [root] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags)
        if let st = stream {
            FSEventStreamSetDispatchQueue(st, DispatchQueue.main)
            FSEventStreamStart(st)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }
        status = "Watching \(URL(fileURLWithPath: root).lastPathComponent)"
        // pick up anything already waiting
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.initialScan(root) }
    }

    func stop() {
        if let st = stream { FSEventStreamStop(st); FSEventStreamInvalidate(st); FSEventStreamRelease(st) }
        stream = nil
        timer?.invalidate(); timer = nil
        pending.removeAll()
    }

    private func inTempFolder(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent.hasPrefix(folderName)
    }

    private func saw(_ paths: [String]) {
        for p in paths where inTempFolder(p) {
            let ext = URL(fileURLWithPath: p).pathExtension.lowercased()
            guard JobQueue.imageExtensions.contains(ext), !URL(fileURLWithPath: p).lastPathComponent.hasPrefix(".") else { continue }
            if pending[p] == nil { pending[p] = (-1, 0) }
        }
    }

    private func initialScan(_ root: String) {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
        var found: [String] = []
        for case let u as URL in e {
            if u.lastPathComponent.hasPrefix(folderName),
               let items = try? fm.contentsOfDirectory(atPath: u.path) {
                for f in items where !f.hasPrefix(".") { found.append(u.appendingPathComponent(f).path) }
                e.skipDescendants()
            }
        }
        DispatchQueue.main.async { [weak self] in self?.saw(found) }
    }

    private func tick() {
        let fm = FileManager.default
        var ready: [URL] = []
        for (p, st) in pending {
            guard let attrs = try? fm.attributesOfItem(atPath: p), let size = attrs[.size] as? Int64 else {
                pending[p] = nil; continue
            }
            if size == st.size && size > 0 {
                if st.stableTicks + 1 >= 2 { ready.append(URL(fileURLWithPath: p)); pending[p] = nil }
                else { pending[p] = (size, st.stableTicks + 1) }
            } else {
                pending[p] = (size, 0)
            }
        }
        let fresh = ready.filter { !JobQueue.shared.isQueued($0.path) }
        if !fresh.isEmpty {
            JobQueue.shared.add(fresh, recipeName: AppSettings.shared.hotFolderRecipe, fromHotFolder: true)
        }
    }
}
