import Foundation
import Combine

// Per-Mac settings
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var dropboxRoot: String {
        didSet {
            // (assigning inside didSet doesn't re-trigger it, so save explicitly)
            if let root = AppSettings.dropboxRoot(from: dropboxRoot), root != dropboxRoot { dropboxRoot = root }
            d.set(dropboxRoot, forKey: "dropboxRoot")
        }
    }
    @Published var recipesFile: String { didSet { d.set(recipesFile, forKey: "recipesFile") } }
    @Published var concurrency: Int { didSet { d.set(concurrency, forKey: "concurrency") } }
    @Published var hotFolderEnabled: Bool { didSet { d.set(hotFolderEnabled, forKey: "hotFolderEnabled") } }
    @Published var hotFolderRoot: String { didSet { d.set(hotFolderRoot, forKey: "hotFolderRoot") } }
    @Published var hotFolderRecipe: String { didSet { d.set(hotFolderRecipe, forKey: "hotFolderRecipe") } }
    @Published var lastRecipe: String { didSet { d.set(lastRecipe, forKey: "lastRecipe") } }
    // Where source files live: decides Brand (Keepers) vs Job routing, and which folders are the category and job.
    @Published var brandFolders: [String] { didSet { d.set(brandFolders, forKey: "brandFolders") } }
    @Published var jobFolders: [String] { didSet { d.set(jobFolders, forKey: "jobFolders") } }

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // The Dropbox folder must be the real Dropbox root (it holds a ".dropbox" marker).
        // A subfolder picked by mistake is walked up to its root; anything else falls back to the default.
        dropboxRoot = AppSettings.dropboxRoot(from: d.string(forKey: "dropboxRoot") ?? "")
            ?? "\(home)/PW Photography Dropbox"
        recipesFile = d.string(forKey: "recipesFile")
            ?? "{dropbox}/Paul Wilkinson/All Our Documents/21. AI Development/Photoshop Addons/PW Derivatives/PW Derivatives Recipes.json"
        concurrency = max(1, d.integer(forKey: "concurrency") == 0 ? 2 : d.integer(forKey: "concurrency"))
        hotFolderEnabled = d.bool(forKey: "hotFolderEnabled")
        hotFolderRoot = d.string(forKey: "hotFolderRoot") ?? "\(home)/Pictures/Active Jobs (Laptop)"
        hotFolderRecipe = d.string(forKey: "hotFolderRecipe") ?? "PW Derivatives"
        lastRecipe = d.string(forKey: "lastRecipe") ?? "PW Derivatives"
        brandFolders = d.stringArray(forKey: "brandFolders") ?? ["/Volumes/Active_Brand/Brand"]
        jobFolders = d.stringArray(forKey: "jobFolders")
            ?? ["\(home)/Pictures/Active Jobs (Laptop)", "/Volumes/ACTIVE_G-RAID/Active Jobs"]
    }

    static func dropboxRoot(from path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var url = URL(fileURLWithPath: path).standardizedFileURL
        let fm = FileManager.default
        while url.path != "/" {
            if fm.fileExists(atPath: url.appendingPathComponent(".dropbox").path) { return url.path }
            url.deleteLastPathComponent()
        }
        return nil
    }

    var recipesURL: URL {
        URL(fileURLWithPath: Tokens.expand(recipesFile, ctx: nil, dropbox: dropboxRoot))
    }
}

// Shared recipe book (a JSON file in Dropbox)
final class RecipeStore: ObservableObject {
    static let shared = RecipeStore()
    @Published var recipes: [Recipe] = []
    @Published var problem: String? = nil
    private var lastLoaded: Date? = nil

    func load() {
        let url = AppSettings.shared.recipesURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            let dir = url.deletingLastPathComponent()
            var isDir: ObjCBool = false
            let dropbox = AppSettings.shared.dropboxRoot
            let dropboxHidden = url.path.hasPrefix(dropbox) && (try? fm.contentsOfDirectory(atPath: dropbox)) == nil
            if dropboxHidden || (fm.fileExists(atPath: dir.path, isDirectory: &isDir) && (try? fm.contentsOfDirectory(atPath: dir.path)) == nil) {
                // The folder is there but macOS won't let us look inside: never overwrite, just say so.
                problem = "Can't reach the shared recipes in “\(dir.lastPathComponent)”. Allow PW Derivatives in System Settings › Privacy & Security › Full Disk Access, then reopen it."
                if recipes.isEmpty { recipes = [Recipe.pwDerivatives()] }
                return
            }
            recipes = [Recipe.pwDerivatives()]
            save()
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let book = try JSONDecoder().decode(RecipeBook.self, from: data)
            recipes = book.recipes.isEmpty ? [Recipe.pwDerivatives()] : book.recipes
            problem = nil
            lastLoaded = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        } catch {
            problem = "Couldn't read the recipes file: \(error.localizedDescription)"
            if recipes.isEmpty { recipes = [Recipe.pwDerivatives()] }
        }
    }

    /// Reload if another Mac has changed the shared file.
    func reloadIfChanged() {
        let url = AppSettings.shared.recipesURL
        guard let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return }
        if lastLoaded == nil || mod > lastLoaded! { load() }
    }

    func save() {
        let url = AppSettings.shared.recipesURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(RecipeBook(recipes: recipes))
            try data.write(to: url, options: .atomic)
            lastLoaded = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            problem = nil
            LightroomActions.sync(recipes)
        } catch {
            problem = "Couldn't save the recipes file: \(error.localizedDescription)"
        }
    }

    func recipe(named name: String) -> Recipe? { recipes.first { $0.name == name } ?? recipes.first }
}

enum Log {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PW Derivatives.log")
    }()
    private static let lock = NSLock()
    static func write(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
