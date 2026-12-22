import Foundation

struct FileReport {
    var source: URL
    var written: [String] = []
    var warnings: [String] = []
    var error: String? = nil
    var sourceDeleted = false
    var ok: Bool { error == nil }
}

final class Processor {
    let recipe: Recipe
    let dropbox: String
    var testRoot: URL? = nil          // when set: write everything under here, never delete or prune
    var pretendDirectory: URL? = nil  // route as if the source lived here (testing)

    private var marks: [UUID: RGBAFloatImage] = [:]
    private let lock = NSLock()

    let brandFolders: [String]
    let jobFolders: [String]

    init(recipe: Recipe, dropbox: String, brandFolders: [String], jobFolders: [String]) {
        self.recipe = recipe
        self.dropbox = dropbox
        self.brandFolders = brandFolders
        self.jobFolders = jobFolders
    }

    private func watermark(_ spec: WatermarkSpec) throws -> RGBAFloatImage {
        lock.lock(); defer { lock.unlock() }
        if let m = marks[spec.id] { return m }
        let path = Tokens.expand(spec.file, ctx: nil, dropbox: dropbox)
        let m = try Imaging.loadWatermark(URL(fileURLWithPath: path))
        marks[spec.id] = m
        return m
    }

    private func remap(_ path: String, ctx: SourceContext) -> String {
        guard let root = testRoot else { return path }
        if path.hasPrefix(ctx.jobPath + "/") {
            return root.appendingPathComponent("job").path + "/" + String(path.dropFirst(ctx.jobPath.count + 1))
        }
        if path.hasPrefix(dropbox + "/") {
            return root.appendingPathComponent("dropbox").path + "/" + String(path.dropFirst(dropbox.count + 1))
        }
        return root.appendingPathComponent("other").path + path
    }

    func process(_ url: URL, progress: @escaping (Double, String) -> Void = { _, _ in }) -> FileReport {
        var report = FileReport(source: url)
        let ctx = SourceContext(directory: pretendDirectory ?? url.deletingLastPathComponent(),
                                brandFolders: brandFolders, jobFolders: jobFolders)
        let info = Meta.read(url)
        let rating = info.ratingMissing ? 0 : info.rating

        let active = recipe.outputs.filter { ctx.holdsAll($0.when, rating: rating, label: info.label) }
        if active.isEmpty {
            report.warnings.append("No outputs in “\(recipe.name)” apply to this file")
            return report
        }
        if info.dateGuessed && !ctx.isBrand {
            report.warnings.append("No capture date: used the file's date for the copyright year and season")
        }

        progress(0.05, "Reading")
        let full: RGBImage
        do {
            let (img, converted) = try Imaging.loadFlattened(url)
            full = img
            if converted { report.warnings.append("Converted to sRGB") }
        } catch {
            report.error = error.localizedDescription
            return report
        }

        // Name
        let base = url.deletingPathExtension().lastPathComponent
        let suffix = recipe.suffixes.first { ctx.holdsAll($0.when, rating: rating, label: info.label) }?.suffix ?? ""
        let docName = base + suffix
        let ext = recipe.extensionUppercase ? "JPG" : "jpg"

        // Metadata fields & keywords
        var fields = Meta.Fields()
        let md = recipe.metadata
        fields.author = md.author; fields.authorPosition = md.authorPosition; fields.captionWriter = md.captionWriter
        fields.city = md.city; fields.state = md.state; fields.country = md.country; fields.website = md.website
        fields.copyright = md.copyrightPrefix + " " + String(info.docDate.prefix(4))
        fields.title = docName
        fields.caption = ctx.caption
        if md.addKeywords {
            let avg = Imaging.averageRGB(full)
            let L = Imaging.labL(avg)
            let tone = L > 70 ? "Light Tone" : (L < 30 ? "Dark Tone" : "Mid Tone")
            var kw: [String] = []
            if !ctx.caption.isEmpty { kw.append(ctx.caption) }
            kw.append(tone)
            kw.append(Meta.daylight(hour: info.captureHour, month: info.captureMonth))
            kw.append("Lightness Value: \(L)")
            kw.append("Hex Value: \(Imaging.hex(avg))")
            kw.append(full.width > full.height ? "Wide Image" : (full.width < full.height ? "Tall Image" : "Square Image"))
            let mm = Int(info.docDate.dropFirst(4).prefix(2)) ?? info.captureMonth
            if let s = Meta.season(month: mm) { kw.append("Season: \(s)") }
            fields.keywords = kw
        }
        let metadata = Meta.merged(source: info.metadata, fields: fields)

        // Size chain: full → each recipe size, largest first (as the script resizes in sequence)
        let chainSizes = Array(Set(recipe.outputs.compactMap { $0.longEdge })).sorted(by: >)
        let neededSizes = Set(active.compactMap { $0.longEdge })
        let smallestNeeded = neededSizes.min() ?? Int.max
        var images: [Int: RGBImage] = [0: full]          // key 0 = full size
        var current = full
        for n in chainSizes where n >= smallestNeeded {
            let (w, h) = Resample.size(forLongEdge: n, width: current.width, height: current.height)
            current = Resample.resize(current, toWidth: w, toHeight: h)
            images[n] = current
        }

        // Values for text watermarks ({cameraModel}, {exposure} …), read once per file
        let tokenValues = MetaTokens.values(url: url, info: info, ctx: ctx, width: full.width, height: full.height,
                                            outputName: docName, recipe: recipe)

        // Encode each distinct (size, quality, watermarks) once, write to every destination
        var encoded: [String: Data] = [:]
        let total = Double(active.count)
        for (i, out) in active.enumerated() {
            progress(0.15 + 0.8 * Double(i) / total, out.name)
            let markIDs = out.markIDs
            let key = "\(out.longEdge ?? 0)-\(out.quality)-\(markIDs.map { $0.uuidString }.joined(separator: ","))"
            var data = encoded[key]
            if data == nil {
                guard var img = images[out.longEdge ?? 0] else { continue }
                var skip = false
                for wid in markIDs {
                    guard let spec = recipe.watermarks.first(where: { $0.id == wid }) else {
                        report.warnings.append("\(out.name): one of its watermarks is missing from the recipe")
                        continue
                    }
                    if spec.isText {
                        img = Watermarker.applyText(spec, values: tokenValues, to: img,
                                                    fullWidth: full.width, fullHeight: full.height)
                        continue
                    }
                    do {
                        let mark = try watermark(spec)
                        img = Watermarker.apply(mark, spec: spec, to: img, fullWidth: full.width, fullHeight: full.height)
                    } catch {
                        report.warnings.append("\(out.name): \(error.localizedDescription)")
                        skip = true
                        break
                    }
                }
                if skip { continue }
                data = JPEGEncoder.encode(img, quality: out.quality, iccProfile: Imaging.srgbProfileData)
                encoded[key] = data
            }
            for dest in out.destinations {
                let expanded = Tokens.expand(dest.template, ctx: ctx, dropbox: dropbox)
                // Never create a top-level Dropbox folder: if it isn't on this Mac (selective sync),
                // creating it makes Dropbox rename ours to "(Selective Sync Conflict)".
                if testRoot == nil, expanded.hasPrefix(dropbox + "/") {
                    let top = String(expanded.dropFirst(dropbox.count + 1).split(separator: "/").first ?? "")
                    if !top.isEmpty, !FileManager.default.fileExists(atPath: dropbox + "/" + top) {
                        let note = "“\(top)” isn't in Dropbox on this Mac (check Selective Sync), so copies for it were skipped"
                        if !report.warnings.contains(note) { report.warnings.append(note) }
                        continue
                    }
                }
                let folder = remap(expanded, ctx: ctx)
                let target = URL(fileURLWithPath: folder).appendingPathComponent("\(docName).\(ext)")
                do {
                    if let w = try Meta.writeJPEG(data!, metadata: metadata, to: target) {
                        report.warnings.append("\(target.lastPathComponent): \(w)")
                    }
                    report.written.append(target.path)
                    if let keep = dest.keepNewest, testRoot == nil { Processor.prune(folder, keep: keep) }
                } catch {
                    report.warnings.append("Couldn't write \(target.path): \(error.localizedDescription)")
                }
            }
        }

        let anyWriteProblem = report.warnings.contains { $0.hasPrefix("Couldn't write") }
        if anyWriteProblem { report.error = "Some outputs couldn't be written" }

        // TIFFs_Temp tidy-up (only after everything was written)
        if recipe.deleteTempSources, testRoot == nil, report.error == nil,
           url.deletingLastPathComponent().lastPathComponent.hasPrefix(recipe.tempFolderName) {
            let fm = FileManager.default
            if (try? fm.removeItem(at: url)) != nil {
                report.sourceDeleted = true
                let dir = url.deletingLastPathComponent()
                if let left = try? fm.contentsOfDirectory(atPath: dir.path).filter({ !$0.hasPrefix(".") }), left.isEmpty {
                    try? fm.removeItem(at: dir)
                }
            }
        }
        progress(1, "Done")
        return report
    }

    static func prune(_ folder: String, keep: Int) {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: folder)
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return }
        let files = items.compactMap { u -> (URL, Date)? in
            guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  v.isRegularFile == true else { return nil }
            return (u, v.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        if files.count > keep {
            for (u, _) in files.prefix(files.count - keep) { try? fm.removeItem(at: u) }
        }
    }
}
