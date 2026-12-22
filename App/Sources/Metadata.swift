import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SourceInfo {
    var rating = 0
    var ratingMissing = true
    var label = ""
    var captureYear = 0, captureMonth = 1, captureDay = 1, captureHour = 12
    var dateGuessed = false
    var docDate = ""                // "YYYYMMDD" (photoshop:DateCreated, else capture date)
    var metadata: CGImageMetadata?
    var props: [CFString: Any] = [:]  // the file's EXIF/TIFF/IPTC dictionaries, for text watermarks
}

enum Meta {
    static func read(_ url: URL) -> SourceInfo {
        var info = SourceInfo()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return info }
        let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil)
        info.metadata = meta
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        info.props = props
        func xmp(_ path: String) -> String? {
            guard let m = meta, let v = CGImageMetadataCopyStringValueWithPath(m, nil, path as CFString) else { return nil }
            let s = v as String
            return s.isEmpty ? nil : s
        }
        if let r = xmp("xmp:Rating"), let n = Int(r) { info.rating = n; info.ratingMissing = false }
        info.label = xmp("xmp:Label") ?? ""

        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let candidates: [String?] = [exif?[kCGImagePropertyExifDateTimeOriginal] as? String,
                                     xmp("exif:DateTimeOriginal"), xmp("xmp:CreateDate"), xmp("photoshop:DateCreated")]
        var parsed: [Int]? = nil
        for c in candidates { if let c = c, let p = parseDate(c) { parsed = p; break } }
        if let p = parsed {
            info.captureYear = p[0]; info.captureMonth = p[1]; info.captureDay = p[2]; info.captureHour = p[3]
        } else {
            info.dateGuessed = true
            let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            let c = Calendar.current.dateComponents([.year, .month, .day, .hour], from: mod)
            info.captureYear = c.year ?? 2000; info.captureMonth = c.month ?? 1
            info.captureDay = c.day ?? 1; info.captureHour = c.hour ?? 12
        }
        if let dc = xmp("photoshop:DateCreated"), let p = parseDateLoose(dc) {
            info.docDate = String(format: "%04d%02d%02d", p[0], p[1], p[2])
        } else {
            info.docDate = String(format: "%04d%02d%02d", info.captureYear, info.captureMonth, info.captureDay)
        }
        return info
    }

    // Script's parseDate: six numbers separated by any single character.
    static func parseDate(_ s: String) -> [Int]? {
        guard let re = try? NSRegularExpression(pattern: "(\\d+).(\\d+).(\\d+).(\\d+).(\\d+).(\\d+)"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        var out: [Int] = []
        for i in 1...6 {
            guard let r = Range(m.range(at: i), in: s), let n = Int(s[r]) else { return nil }
            out.append(n)
        }
        return out
    }

    static func parseDateLoose(_ s: String) -> [Int]? {
        guard let re = try? NSRegularExpression(pattern: "(\\d{4}).?(\\d{2}).?(\\d{2})"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        var out: [Int] = []
        for i in 1...3 {
            guard let r = Range(m.range(at: i), in: s), let n = Int(s[r]) else { return nil }
            out.append(n)
        }
        return out
    }

    // MARK: keywords (script: calculateDaylightCondition, getSeason, lightness)

    static let sunrise = [8, 7, 6, 6, 5, 4, 5, 5, 6, 7, 7, 8]
    static let sunset = [16, 17, 18, 19, 20, 21, 21, 20, 19, 18, 16, 15]

    static func daylight(hour: Int, month: Int) -> String {
        let up = sunrise[month - 1], down = sunset[month - 1]
        if hour > up + 1 && hour < down - 1 { return "Daytime Image" }
        if abs(hour - up) <= 1 { return "Dawn Image" }
        if abs(hour - down) <= 1 { return "Sunset Image" }
        return "Night Image"
    }

    static func season(month: Int) -> String? {
        switch month {
        case 12, 1, 2: return "Winter"
        case 3, 4, 5: return "Spring"
        case 6, 7, 8: return "Summer"
        case 9, 10, 11: return "Autumn"
        default: return nil
        }
    }

    // MARK: writing

    struct Fields {
        var author = "", authorPosition = "", captionWriter = ""
        var city = "", state = "", country = "", website = ""
        var copyright = "", title = "", caption = ""
        var keywords: [String] = []
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func fieldsXMP(_ f: Fields) -> Data {
        func alt(_ name: String, _ v: String) -> String {
            "<\(name)><rdf:Alt><rdf:li xml:lang=\"x-default\">\(esc(v))</rdf:li></rdf:Alt></\(name)>"
        }
        let subjects = f.keywords.map { "<rdf:li>\(esc($0))</rdf:li>" }.joined()
        let x = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" xmlns:xmpRights="http://ns.adobe.com/xap/1.0/rights/" \
        photoshop:AuthorsPosition="\(esc(f.authorPosition))" photoshop:CaptionWriter="\(esc(f.captionWriter))" \
        photoshop:City="\(esc(f.city))" photoshop:State="\(esc(f.state))" photoshop:Country="\(esc(f.country))" \
        xmpRights:WebStatement="\(esc(f.website))" xmpRights:Marked="True">\
        <dc:creator><rdf:Seq><rdf:li>\(esc(f.author))</rdf:li></rdf:Seq></dc:creator>\
        \(alt("dc:rights", f.copyright))\(alt("dc:title", f.title))\(alt("dc:description", f.caption))\
        <dc:subject><rdf:Bag>\(subjects)</rdf:Bag></dc:subject>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        return Data(x.utf8)
    }

    static let replacedPaths = ["dc:creator", "dc:rights", "dc:title", "dc:description", "dc:subject",
                                "photoshop:AuthorsPosition", "photoshop:CaptionWriter", "photoshop:City",
                                "photoshop:State", "photoshop:Country", "xmpRights:WebStatement", "xmpRights:Marked"]

    /// Builds the output metadata: the source's metadata with our fields laid over it.
    static func merged(source: CGImageMetadata?, fields: Fields) -> CGImageMetadata {
        let m: CGMutableImageMetadata = source.map { CGImageMetadataCreateMutableCopy($0)! } ?? CGImageMetadataCreateMutable()
        for p in replacedPaths { CGImageMetadataRemoveTagWithPath(m, nil, p as CFString) }
        // The composite is upright and flattened; drop values that no longer describe it.
        for p in ["tiff:Orientation", "exif:PixelXDimension", "exif:PixelYDimension",
                  "tiff:ImageWidth", "tiff:ImageLength", "photoshop:History", "xmpMM:History"] {
            CGImageMetadataRemoveTagWithPath(m, nil, p as CFString)
        }
        if let ours = CGImageMetadataCreateFromXMPData(fieldsXMP(fields) as CFData) {
            CGImageMetadataEnumerateTagsUsingBlock(ours, nil, nil) { path, tag in
                CGImageMetadataSetTagWithPath(m, nil, path, tag)
                return true
            }
        }
        return m
    }

    /// Writes encoded JPEG bytes plus metadata to `url`, without recompressing.
    /// Returns a warning if metadata couldn't be attached (the image is still written).
    static func writeJPEG(_ jpeg: Data, metadata: CGImageMetadata, to url: URL) throws -> String? {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".pwd-\(UUID().uuidString).tmp")
        var warning: String? = nil
        var wrote = false
        if let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
           let dst = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            let opts: [CFString: Any] = [kCGImageDestinationMetadata: metadata,
                                         kCGImageDestinationMergeMetadata: false]
            var err: Unmanaged<CFError>? = nil
            if CGImageDestinationCopyImageSource(dst, src, opts as CFDictionary, &err) {
                wrote = true
            } else {
                let why = err.map { ($0.takeRetainedValue() as Error).localizedDescription } ?? "unknown"
                warning = "metadata not written (\(why))"
            }
        }
        if !wrote {
            try? fm.removeItem(at: tmp)
            try jpeg.write(to: tmp)
        }
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: tmp, to: url)
        return warning
    }
}
