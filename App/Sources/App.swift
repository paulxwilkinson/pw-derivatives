import SwiftUI
import UniformTypeIdentifiers
import AppKit

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--process") {
            CLI.run(Array(CommandLine.arguments.dropFirst()))
            exit(0)
        }
        PWDerivativesApp.main()
    }
}

struct PWDerivativesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var settings = AppSettings.shared
    @StateObject var store = RecipeStore.shared
    @StateObject var queue = JobQueue.shared
    @StateObject var hot = HotFolder.shared

    var body: some Scene {
        Window("PW Derivatives", id: "main") {   // one window; files are added to its queue
            MainView()
                .environmentObject(settings).environmentObject(store)
                .environmentObject(queue).environmentObject(hot)
                .frame(minWidth: 640, minHeight: 420)
        }
        Window("Recipes", id: "recipes") {
            RecipeEditor()
                .environmentObject(settings).environmentObject(store)
                .frame(minWidth: 820, minHeight: 560)
        }
        Settings {
            SettingsView()
                .environmentObject(settings).environmentObject(store).environmentObject(hot)
                .frame(width: 560)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        RecipeStore.shared.load()
        HotFolder.shared.restart()
        LightroomActions.sync(RecipeStore.shared.recipes)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        RecipeStore.shared.reloadIfChanged()
    }
    // Files dropped on the Dock icon or Finder "Open With"
    // Lightroom and Finder may hand over a folder's files in many small batches.
    // Gather them for a moment, then add them and bring the window forward once.
    private var pendingOpen: [URL] = []
    private var openTimer: Timer?

    func application(_ application: NSApplication, open urls: [URL]) {
        pendingOpen.append(contentsOf: urls)
        openTimer?.invalidate()
        openTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            let batch = self.pendingOpen
            self.pendingOpen.removeAll()
            // Job tickets from a Lightroom "PW Derivatives – <recipe>" entry carry their recipe.
            let tickets = batch.filter { $0.pathExtension.lowercased() == "pwjob" }
            let plain = batch.filter { $0.pathExtension.lowercased() != "pwjob" }
            RecipeStore.shared.reloadIfChanged()
            for t in tickets {
                guard let ticket = LightroomActions.readTicket(t) else { continue }
                let (key, files) = ticket
                var name = AppSettings.shared.lastRecipe
                if let k = key {
                    if let r = LightroomActions.recipe(forKey: k, in: RecipeStore.shared.recipes) { name = r.name }
                    else { Log.write("Lightroom asked for recipe “\(k)”, which doesn't exist; used “\(name)”") }
                }
                JobQueue.shared.add(files, recipeName: name)
            }
            if !plain.isEmpty { JobQueue.shared.add(plain, recipeName: AppSettings.shared.lastRecipe) }
            // Don't pull the app forward: files from the Inbox helper should arrive quietly.
            // Just make sure the queue window exists (it stays behind whatever you're using).
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), !w.isVisible {
                w.orderBack(nil)
            }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busy = JobQueue.shared.items.contains { $0.state == .working || $0.state == .waiting }
        if !busy { return .terminateNow }
        let a = NSAlert()
        a.messageText = "Files are still being processed"
        a.informativeText = "Quitting now leaves the rest of the queue unprocessed."
        a.addButton(withTitle: "Keep Working"); a.addButton(withTitle: "Quit")
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

struct MainView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: RecipeStore
    @EnvironmentObject var queue: JobQueue
    @EnvironmentObject var hot: HotFolder
    @Environment(\.openWindow) var openWindow
    @State var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Recipe", selection: $settings.lastRecipe) {
                    ForEach(store.recipes) { r in Text(r.name).tag(r.name) }
                }
                .frame(maxWidth: 280)
                Button("Add Files…") { chooseFiles() }
                Button("Edit Recipes") { openWindow(id: "recipes") }
                Spacer()
                Label(hot.status, systemImage: settings.hotFolderEnabled ? "folder.badge.gearshape" : "folder")
                    .foregroundStyle(settings.hotFolderEnabled ? Color.primary : Color.secondary)
                    .font(.callout)
            }
            .padding(12)
            if let p = store.problem {
                Text(p).foregroundStyle(.red).font(.callout).padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            ZStack {
                if queue.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.stack").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Drop images or folders here").font(.title3)
                        Text("They'll be processed with “\(settings.lastRecipe)”").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(queue.items) { item in QueueRow(item: item) }
                }
                if targeted {
                    RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 3).padding(8)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
                var urls: [URL] = []
                let group = DispatchGroup()
                for p in providers {
                    group.enter()
                    _ = p.loadObject(ofClass: URL.self) { u, _ in
                        DispatchQueue.main.async {
                            if let u = u { urls.append(u) }
                            group.leave()
                        }
                    }
                }
                group.notify(queue: .main) {
                    DispatchQueue.main.async { queue.add(urls, recipeName: settings.lastRecipe) }
                }
                return true
            }
            Divider()
            HStack {
                Text(queue.summary).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Retry Flagged") { queue.retryFlagged() }
                    .disabled(!queue.items.contains { $0.state == .flagged || $0.state == .failed })
                Button("Clear Finished") { queue.clearFinished() }
                    .disabled(!queue.items.contains { $0.state == .done })
            }
            .padding(10)
        }
    }

    func chooseFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true; p.canChooseFiles = true
        if p.runModal() == .OK { queue.add(p.urls, recipeName: settings.lastRecipe) }
    }
}

struct QueueRow: View {
    @ObservedObject var item: QueueItem
    @State var expanded = false

    var icon: (String, Color) {
        switch item.state {
        case .waiting: return ("clock", .secondary)
        case .working: return ("gearshape.2", .accentColor)
        case .done: return ("checkmark.circle.fill", .green)
        case .flagged: return ("exclamationmark.triangle.fill", .orange)
        case .failed: return ("xmark.octagon.fill", .red)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon.0).foregroundStyle(icon.1)
                Text(item.url.lastPathComponent).fontWeight(.medium)
                if item.fromHotFolder { Text("hot folder").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if item.state == .working {
                    Text(item.step).font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: item.progress).frame(width: 120)
                } else {
                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                }
                if !item.warnings.isEmpty || !item.written.isEmpty {
                    Button(expanded ? "Hide" : "Details") { expanded.toggle() }.buttonStyle(.link).font(.caption)
                }
            }
            if expanded {
                ForEach(item.warnings, id: \.self) { w in
                    Text("• \(w)").font(.caption).foregroundStyle(.orange)
                }
                ForEach(item.written, id: \.self) { p in
                    Text(p).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        .onTapGesture { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
