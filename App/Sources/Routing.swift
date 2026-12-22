import Foundation

// Works out where a source file sits: Brand (Keepers) or a job, and its category and job names.
//
// The Brand and Job folders come from Settings:
//   Brand folder / <any> / <category> / <sub-type> / …   (e.g. Brand › 1. PW Keepers › Portraits › …)
//   Job folder   / <category> / <job> / …                (e.g. Active Jobs › 03 Portraits › 261003 … › …)
// A file outside all of them falls back to analyzePath() from PW_Derivatives_2023.jsx,
// which splits the "~/…" form of the path on "/" and inspects the items.

struct SourceContext {
    let isBrand: Bool
    let isJob: Bool
    let jobPath: String         // absolute path of the job folder (or sub-type for Brand)
    let job: String
    let category: String
    let caption: String

    init(directory: URL, brandFolders: [String] = [], jobFolders: [String] = []) {
        let dir = SourceContext.normalise(directory.path)

        if let (root, rel) = SourceContext.match(dir, in: brandFolders) {
            func r(_ i: Int) -> String { i < rel.count ? rel[i] : "" }
            isBrand = true; isJob = false
            category = r(1)
            job = r(2)
            caption = job
            jobPath = ([root] + rel.prefix(3)).joined(separator: "/")
            return
        }
        if let (root, rel) = SourceContext.match(dir, in: jobFolders), rel.count >= 2 {
            isBrand = false; isJob = true
            category = rel[0]
            job = rel[1]
            caption = "\(category), \(job)"
            jobPath = "\(root)/\(category)/\(job)"
            return
        }

        // Legacy rules (the original script's behaviour)
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var p = directory.standardizedFileURL.path
        if p.hasPrefix(home + "/") { p = "~" + p.dropFirst(home.count) }
        else if p == home { p = "~" }
        let items = p.components(separatedBy: "/")

        let brand = items.count > 2 && items[2] == "Brand"
        isBrand = brand
        isJob = !brand

        var idx = brand ? 5 : 4
        if !brand {
            for i in 0..<min(5, items.count) where SourceContext.jsNumber(String(items[i].prefix(6))) > 100 {
                idx = i
                break
            }
        }
        func item(_ i: Int) -> String { (i >= 0 && i < items.count) ? items[i] : "" }
        job = item(idx)
        category = item(idx - 1)
        caption = brand ? item(idx) : "\(item(idx - 1)), \(item(idx))"

        let upto = items.prefix(idx + 1).joined(separator: "/")
        jobPath = upto.hasPrefix("~") ? home + upto.dropFirst() : upto
    }

    /// Absolute, symlinks resolved, no trailing slash; "~" expanded.
    static func normalise(_ path: String) -> String {
        let t = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (t as NSString).expandingTildeInPath
        var s = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath().path
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// The most specific configured folder containing `dir`, and the folder names below it.
    static func match(_ dir: String, in roots: [String]) -> (root: String, rel: [String])? {
        let lower = dir.lowercased()
        var best: String? = nil
        for r in roots where !r.trimmingCharacters(in: .whitespaces).isEmpty {
            let n = normalise(r)
            let nl = n.lowercased()
            if lower == nl || lower.hasPrefix(nl == "/" ? "/" : nl + "/") {   // APFS/HFS+ are case-insensitive
                if best == nil || n.count > best!.count { best = n }
            }
        }
        guard let b = best else { return nil }
        let root = String(dir.prefix(b.count))                                 // keep the folder's own spelling
        let rel = dir.dropFirst(b.count).split(separator: "/").map(String.init)
        return (root, rel)
    }

    // JavaScript Number(): trims whitespace, "" → 0, anything non-numeric → NaN.
    static func jsNumber(_ s: String) -> Double {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        return Double(t) ?? .nan
    }

    func holds(_ p: Predicate, rating: Int, label: String) -> Bool {
        switch p {
        case .jobFolder: return isJob
        case .brandFolder: return isBrand
        case .fiveStars: return rating == 5
        case .blueLabel: return label == "Blue"
        }
    }

    func holdsAll(_ ps: [Predicate], rating: Int, label: String) -> Bool {
        ps.allSatisfy { holds($0, rating: rating, label: label) }
    }
}

enum Tokens {
    static func expand(_ template: String, ctx: SourceContext?, dropbox: String) -> String {
        var s = template
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        s = s.replacingOccurrences(of: "{dropbox}", with: dropbox)
        s = s.replacingOccurrences(of: "{home}", with: home)
        if let c = ctx {
            s = s.replacingOccurrences(of: "{jobPath}", with: c.jobPath)
            s = s.replacingOccurrences(of: "{job}", with: c.job)
            s = s.replacingOccurrences(of: "{category}", with: c.category)
            s = s.replacingOccurrences(of: "{caption}", with: c.caption)
        }
        if s.hasPrefix("~/") { s = home + s.dropFirst() }
        return s
    }

    static let help = "{jobPath}  {job}  {category}  {caption}  {dropbox}  {home}"
}
