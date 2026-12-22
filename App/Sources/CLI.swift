import Foundation

// Command-line mode, used for testing against Photoshop's outputs:
//   "PW Derivatives" --process [--recipe NAME] [--test-root DIR] [--pretend-dir DIR]
//                    [--dropbox DIR] [--recipes-file FILE]
//                    [--brand-folder DIR]… [--job-folder DIR]… [--no-folders] files…
// --brand-folder / --job-folder (repeatable) replace the folders from Settings; --no-folders uses only the old path rules.
// With --test-root, every output goes under DIR (job/…, dropbox/…) and nothing is deleted or pruned.

enum CLI {
    static func run(_ args: [String]) {
        var recipeName: String? = nil
        var testRoot: URL? = nil
        var pretend: URL? = nil
        var dropbox = AppSettings.shared.dropboxRoot
        var recipesFile: String? = nil
        var brandFolders: [String]? = nil
        var jobFolders: [String]? = nil
        var noFolders = false
        var files: [URL] = []
        var i = 0
        while i < args.count {
            let a = args[i]
            func next() -> String? { i += 1; return i < args.count ? args[i] : nil }
            switch a {
            case "--process": break
            case "--recipe": recipeName = next()
            case "--test-root": if let v = next() { testRoot = URL(fileURLWithPath: v) }
            case "--pretend-dir": if let v = next() { pretend = URL(fileURLWithPath: v) }
            case "--dropbox": if let v = next() { dropbox = v }
            case "--recipes-file": recipesFile = next()
            case "--brand-folder": if let v = next() { brandFolders = (brandFolders ?? []) + [v] }
            case "--job-folder": if let v = next() { jobFolders = (jobFolders ?? []) + [v] }
            case "--no-folders": noFolders = true
            default:
                if !a.hasPrefix("-") { files.append(URL(fileURLWithPath: a)) }
            }
            i += 1
        }
        // Read recipes without touching this Mac's saved settings.
        var recipes: [Recipe] = []
        let rfPath = recipesFile.map { Tokens.expand($0, ctx: nil, dropbox: dropbox) }
            ?? Tokens.expand(AppSettings.shared.recipesFile, ctx: nil, dropbox: dropbox)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: rfPath)),
           let book = try? JSONDecoder().decode(RecipeBook.self, from: data) {
            recipes = book.recipes
        }
        if recipes.isEmpty { recipes = [Recipe.pwDerivatives()]; print("(Using the built-in PW Derivatives recipe)") }
        let wanted = recipeName ?? AppSettings.shared.lastRecipe
        guard let recipe = recipes.first(where: { $0.name == wanted }) ?? recipes.first else {
            print("No recipe found"); return
        }
        var expanded: [URL] = []
        let fm = FileManager.default
        for f in files {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: f.path, isDirectory: &isDir), isDir.boolValue {
                let items = (try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                expanded += items.filter { JobQueue.imageExtensions.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
            } else { expanded.append(f) }
        }
        print("Recipe: \(recipe.name) · \(expanded.count) file(s)" + (testRoot.map { " · test output in \($0.path)" } ?? ""))
        let p = Processor(recipe: recipe, dropbox: dropbox,
                          brandFolders: noFolders ? [] : (brandFolders ?? AppSettings.shared.brandFolders),
                          jobFolders: noFolders ? [] : (jobFolders ?? AppSettings.shared.jobFolders))
        p.testRoot = testRoot
        p.pretendDirectory = pretend
        var lines: [String] = []
        for f in expanded {
            let t0 = Date()
            let r = autoreleasepool { p.process(f) }
            let secs = String(format: "%.1f", Date().timeIntervalSince(t0))
            var line = "\(f.lastPathComponent): \(r.written.count) written in \(secs)s"
            if let e = r.error { line += " · ERROR \(e)" }
            for w in r.warnings { line += "\n    ! \(w)" }
            for w in r.written { line += "\n    → \(w)" }
            print(line); lines.append(line)
        }
        if let root = testRoot {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            try? lines.joined(separator: "\n").write(to: root.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        }
    }
}
