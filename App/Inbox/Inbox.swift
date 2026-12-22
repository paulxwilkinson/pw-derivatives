import AppKit

// PW Derivatives Inbox — a background-only helper for Lightroom's "After Export" menu.
//
// Lightroom hands files over one at a time; a normal app is brought forward for each,
// which flickers. This helper has no window or Dock icon, so nothing comes forward.
// It gathers the files, writes a small job ticket (which recipe + the file list),
// hands the ticket to PW Derivatives in the background, and quits.
//
// Which recipe? Taken from this helper's own name. PW Derivatives puts one copy of the
// helper per recipe into Lightroom's Export Actions folder, named
// "PW Derivatives – <recipe>.app". The plain "PW Derivatives Inbox" uses whichever
// recipe is currently selected in the app.

let recipePrefix = "PW Derivatives – "

final class InboxDelegate: NSObject, NSApplicationDelegate {
    private var urls: [URL] = []
    private var timer: Timer?
    private var idleExit: Timer?

    private var recipeKey: String? {
        let name = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
        return name.hasPrefix(recipePrefix) ? String(name.dropFirst(recipePrefix.count)) : nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        idleExit = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { _ in NSApp.terminate(nil) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        self.urls.append(contentsOf: urls)
        idleExit?.invalidate()
        timer?.invalidate()
        // Lightroom sends files a fraction of a second apart; wait for a quiet second.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in self?.forward() }
    }

    private func forward() {
        let batch = urls
        urls.removeAll()
        guard !batch.isEmpty else { NSApp.terminate(nil); return }

        // Write the job ticket
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PW Derivatives/Tickets", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let ticket = dir.appendingPathComponent("\(UUID().uuidString).pwjob")
        var body: [String: Any] = ["files": batch.map { $0.path }]
        if let key = recipeKey { body["recipe"] = key }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted]),
              (try? data.write(to: ticket, options: .atomic)) != nil else { NSApp.terminate(nil); return }

        let ws = NSWorkspace.shared
        let app = ws.urlForApplication(withBundleIdentifier: "com.paulwilkinson.pwderivatives")
            ?? URL(fileURLWithPath: "/Applications/PW Derivatives.app")
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.addsToRecentItems = false
        ws.open([ticket], withApplicationAt: app, configuration: cfg) { _, _ in
            DispatchQueue.main.async {
                // Stay a moment in case Lightroom sends a late file, then quit.
                self.idleExit = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in NSApp.terminate(nil) }
            }
        }
    }
}

let app = NSApplication.shared
let delegate = InboxDelegate()
app.delegate = delegate
app.setActivationPolicy(.prohibited)
app.run()
