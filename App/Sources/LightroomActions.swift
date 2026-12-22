import Foundation

// Keeps Lightroom's "After Export" menu in step with the recipes:
// one "PW Derivatives – <recipe>.app" per recipe in Lightroom's Export Actions folder,
// each a copy of the Inbox helper (which reads the recipe from its own name).
// Also reads the job tickets those helpers hand over.

enum LightroomActions {
    static let prefix = "PW Derivatives – "
    static let inbox = URL(fileURLWithPath: "/Applications/PW Derivatives Inbox.app")
    static var exportActions: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Adobe/Lightroom/Export Actions", isDirectory: true)
    }

    /// A recipe name made safe for a file name. The same key is used to find the recipe again.
    static func key(_ recipeName: String) -> String {
        recipeName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func recipe(forKey k: String, in recipes: [Recipe]) -> Recipe? {
        recipes.first { key($0.name) == k } ?? recipes.first { key($0.name).caseInsensitiveCompare(k) == .orderedSame }
    }

    /// Returns a note for the user when Lightroom will need a restart to see a change.
    @discardableResult
    static func sync(_ recipes: [Recipe]) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: inbox.path) else { return nil }
        let dir = exportActions
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let wanted = Set(recipes.map { prefix + key($0.name) + ".app" })
        var changed = false

        // Remove entries for recipes that no longer exist
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        where name.hasPrefix(prefix) && name.hasSuffix(".app") && !wanted.contains(name) {
            try? fm.removeItem(at: dir.appendingPathComponent(name)); changed = true
        }
        // Add or refresh one per recipe
        let inboxExe = inbox.appendingPathComponent("Contents/MacOS/PW Derivatives Inbox")
        let inboxDate = (try? inboxExe.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        for name in wanted {
            let dest = dir.appendingPathComponent(name)
            let destExe = dest.appendingPathComponent("Contents/MacOS/PW Derivatives Inbox")
            let destDate = (try? destExe.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if fm.fileExists(atPath: destExe.path), destDate == inboxDate { continue }
            try? fm.removeItem(at: dest)
            if (try? fm.copyItem(at: inbox, to: dest)) != nil { changed = true }
            else { Log.write("Couldn't add \(name) to Lightroom's Export Actions") }
        }
        return changed ? "Lightroom's After Export menu has been updated — restart Lightroom to see it." : nil
    }

    /// Reads a job ticket from the Inbox helper: (recipe key or nil, files).
    static func readTicket(_ url: URL) -> (String?, [URL])? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = obj["files"] as? [String] else { return nil }
        try? FileManager.default.removeItem(at: url)
        return (obj["recipe"] as? String, files.map { URL(fileURLWithPath: $0) })
    }
}
