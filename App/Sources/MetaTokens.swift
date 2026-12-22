import Foundation
import ImageIO

// Values for text-watermark {tokens}. Token names match the MPP "Copy EXIF Data" Lightroom plugin
// (cameraModel, lens, exposure, aperture, isoSpeedRating, focalLength, the …Numeric variants, flash …),
// so a template written there works here. Extras cover IPTC fields, the job and the output.
// Values come from the file's EXIF/TIFF/IPTC, falling back to its XMP (PSDs from Lightroom carry both).

struct TokenDef: Identifiable { let key: String; let label: String; var id: String { key } }
struct TokenGroup: Identifiable { let name: String; let tokens: [TokenDef]; var id: String { name } }

enum MetaTokens {
    static let groups: [TokenGroup] = [
        TokenGroup(name: "Exposure", tokens: [
            TokenDef(key: "exposure", label: "Exposure (1/160 sec at f/10)"),
            TokenDef(key: "shutterSpeedNumeric", label: "Shutter speed (1/160)"),
            TokenDef(key: "aperture", label: "Aperture (f/10)"),
            TokenDef(key: "apertureNumeric", label: "Aperture (10)"),
            TokenDef(key: "isoSpeedRating", label: "ISO (ISO 250)"),
            TokenDef(key: "isoNumeric", label: "ISO (250)"),
            TokenDef(key: "focalLength", label: "Focal length (150 mm)"),
            TokenDef(key: "focalLengthNumeric", label: "Focal length (150)"),
            TokenDef(key: "focalLength35", label: "Focal length, 35mm equivalent"),
            TokenDef(key: "exposureBias", label: "Exposure compensation"),
            TokenDef(key: "flash", label: "Flash (Fired / Did not fire)"),
            TokenDef(key: "flashFired", label: "Flash fired (Yes / No)"),
        ]),
        TokenGroup(name: "Camera", tokens: [
            TokenDef(key: "cameraMake", label: "Camera make"),
            TokenDef(key: "cameraModel", label: "Camera"),
            TokenDef(key: "lens", label: "Lens"),
        ]),
        TokenGroup(name: "Date", tokens: [
            TokenDef(key: "dateTimeOriginal", label: "Date and time taken"),
            TokenDef(key: "date", label: "Date taken"),
            TokenDef(key: "time", label: "Time taken"),
            TokenDef(key: "year", label: "Year taken"),
        ]),
        TokenGroup(name: "File", tokens: [
            TokenDef(key: "fileName", label: "File name"),
            TokenDef(key: "baseName", label: "File name (no extension)"),
            TokenDef(key: "outputName", label: "Output file name"),
            TokenDef(key: "dimensions", label: "Dimensions (full size)"),
        ]),
        TokenGroup(name: "Description", tokens: [
            TokenDef(key: "title", label: "Title"),
            TokenDef(key: "caption", label: "Caption"),
            TokenDef(key: "creator", label: "Creator"),
            TokenDef(key: "copyright", label: "Copyright"),
            TokenDef(key: "city", label: "City"),
            TokenDef(key: "state", label: "County / state"),
            TokenDef(key: "country", label: "Country"),
            TokenDef(key: "keywords", label: "Keywords"),
            TokenDef(key: "rating", label: "Rating (★★★★★)"),
            TokenDef(key: "label", label: "Colour label"),
        ]),
        TokenGroup(name: "Job", tokens: [
            TokenDef(key: "job", label: "Job folder"),
            TokenDef(key: "category", label: "Category"),
            TokenDef(key: "jobCaption", label: "Category, job"),
        ]),
    ]

    /// Example values for the preview before a sample image is chosen.
    static let demo: [String: String] = [
        "exposure": "1/160 sec at f/10", "shutterSpeedNumeric": "1/160", "aperture": "f/10", "apertureNumeric": "10",
        "isoSpeedRating": "ISO 250", "isoNumeric": "250", "focalLength": "150 mm", "focalLengthNumeric": "150",
        "focalLength35": "150 mm", "exposureBias": "0 EV", "flash": "Fired", "flashFired": "Yes",
        "cameraMake": "Nikon", "cameraModel": "NIKON Z 9", "lens": "NIKKOR Z 70-200mm f/2.8 VR S",
        "dateTimeOriginal": "3 Oct 2026, 13:51", "date": "3 Oct 2026", "time": "13:51", "year": "2026",
        "fileName": "261003SAMP_0039.psd", "baseName": "261003SAMP_0039", "outputName": "261003SAMP_0039_PW",
        "dimensions": "7143 x 5000", "title": "261003SAMP_0039_PW", "creator": "Paul Wilkinson",
        "copyright": "Copyright (c) Paul Wilkinson 2026", "city": "Haddenham", "state": "Bucks", "country": "UK",
        "rating": "★★★★★", "label": "Blue", "job": "261003 Sample Family", "category": "03 Portraits - Lifestyle and Studio",
        "jobCaption": "03 Portraits - Lifestyle and Studio, 261003 Sample Family",
    ]

    static func values(url: URL, info: SourceInfo, ctx: SourceContext?, width: Int, height: Int,
                       outputName: String, recipe: Recipe?) -> [String: String] {
        var v: [String: String] = [:]
        let p = info.props
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = p[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]

        func xmpStrings(_ path: String) -> [String] {
            guard let m = info.metadata, let tag = CGImageMetadataCopyTagWithPath(m, nil, path as CFString),
                  let val = CGImageMetadataTagCopyValue(tag) else { return [] }
            if let s = val as? String { return [s] }
            if let arr = val as? [Any] {
                return arr.compactMap { item -> String? in
                    if let s = item as? String { return s }
                    let obj = item as AnyObject
                    if CFGetTypeID(obj) == CGImageMetadataTagGetTypeID() {
                        let t = obj as! CGImageMetadataTag
                        return CGImageMetadataTagCopyValue(t) as? String
                    }
                    return nil
                }
            }
            return []
        }
        func xmp(_ paths: String...) -> String? {
            for path in paths {
                if let s = xmpStrings(path).first?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
            }
            return nil
        }
        func rational(_ s: String) -> Double? {
            let parts = s.split(separator: "/")
            if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b != 0 { return a / b }
            return Double(s)
        }
        func num(_ any: Any?) -> Double? {
            if let d = any as? Double { return d }
            if let n = any as? NSNumber { return n.doubleValue }
            if let a = any as? [Any], let f = a.first { return num(f) }
            if let s = any as? String { return rational(s) }
            return nil
        }
        func str(_ any: Any?) -> String? {
            if let s = any as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            if let a = any as? [String], !a.isEmpty { return a.joined(separator: ", ") }
            return nil
        }
        func fmt(_ d: Double) -> String {
            abs(d.rounded() - d) < 0.05 ? String(Int(d.rounded())) : String(format: "%.1f", d)
        }

        // Exposure
        let shutter = num(exif[kCGImagePropertyExifExposureTime]) ?? xmp("exif:ExposureTime").flatMap(rational)
        let fnum = num(exif[kCGImagePropertyExifFNumber]) ?? xmp("exif:FNumber").flatMap(rational)
        let iso = num(exif[kCGImagePropertyExifISOSpeedRatings])
            ?? xmp("exif:ISOSpeedRatings[1]", "exif:ISOSpeedRatings[0]", "exifEX:PhotographicSensitivity").flatMap(rational)
        let focal = num(exif[kCGImagePropertyExifFocalLength]) ?? xmp("exif:FocalLength").flatMap(rational)
        let focal35 = num(exif[kCGImagePropertyExifFocalLenIn35mmFilm]) ?? xmp("exif:FocalLengthIn35mmFilm").flatMap(rational)
        let bias = num(exif[kCGImagePropertyExifExposureBiasValue]) ?? xmp("exif:ExposureBiasValue").flatMap(rational)

        var shutterText: String? = nil
        if let t = shutter, t > 0 { shutterText = t >= 1 ? fmt(t) : "1/\(Int((1 / t).rounded()))" }
        if let st = shutterText { v["shutterSpeedNumeric"] = st }
        if let f = fnum { v["aperture"] = "f/\(fmt(f))"; v["apertureNumeric"] = fmt(f) }
        if let st = shutterText, let f = fnum { v["exposure"] = "\(st) sec at f/\(fmt(f))" }
        else if let st = shutterText { v["exposure"] = "\(st) sec" }
        if let i = iso { v["isoSpeedRating"] = "ISO \(fmt(i))"; v["isoNumeric"] = fmt(i) }
        if let f = focal { v["focalLength"] = "\(fmt(f)) mm"; v["focalLengthNumeric"] = fmt(f) }
        if let f = focal35, f > 0 { v["focalLength35"] = "\(fmt(f)) mm" }
        if let b = bias { v["exposureBias"] = (b > 0 ? "+" : "") + fmt(b) + " EV" }

        var fired: Bool? = nil
        if let f = num(exif[kCGImagePropertyExifFlash]) { fired = (Int(f) & 1) == 1 }
        else if let s = xmp("exif:Flash/exif:Fired", "exif:Flash.exif:Fired") { fired = s.lowercased() == "true" }
        if let f = fired { v["flash"] = f ? "Fired" : "Did not fire"; v["flashFired"] = f ? "Yes" : "No" }

        // Camera
        if let s = str(tiff[kCGImagePropertyTIFFMake]) ?? xmp("tiff:Make") { v["cameraMake"] = s }
        if let s = str(tiff[kCGImagePropertyTIFFModel]) ?? xmp("tiff:Model") { v["cameraModel"] = s }
        if let s = str(exif[kCGImagePropertyExifLensModel]) ?? str(aux[kCGImagePropertyExifAuxLensModel])
            ?? xmp("aux:Lens", "exifEX:LensModel") { v["lens"] = s }

        // Date
        let rawDate = str(exif[kCGImagePropertyExifDateTimeOriginal])
            ?? xmp("exif:DateTimeOriginal", "photoshop:DateCreated", "xmp:CreateDate")
        if let r = rawDate, let d = Meta.parseDate(r) {
            let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            let mon = (1...12).contains(d[1]) ? months[d[1] - 1] : "\(d[1])"
            let date = "\(d[2]) \(mon) \(d[0])", time = String(format: "%02d:%02d", d[3], d[4])
            v["date"] = date; v["time"] = time; v["year"] = String(d[0]); v["dateTimeOriginal"] = "\(date), \(time)"
        }

        // File
        v["fileName"] = url.lastPathComponent
        v["baseName"] = url.deletingPathExtension().lastPathComponent
        v["outputName"] = outputName
        v["dimensions"] = "\(width) x \(height)"

        // Description (the file's own values first, then the recipe's)
        let md = recipe?.metadata
        if let s = str(iptc[kCGImagePropertyIPTCObjectName]) ?? xmp("dc:title") { v["title"] = s } else { v["title"] = outputName }
        if let s = str(iptc[kCGImagePropertyIPTCCaptionAbstract]) ?? xmp("dc:description") { v["caption"] = s }
        else if let c = ctx?.caption, !c.isEmpty { v["caption"] = c }
        if let s = str(iptc[kCGImagePropertyIPTCByline]) ?? xmp("dc:creator") ?? md?.author { v["creator"] = s }
        if let s = str(iptc[kCGImagePropertyIPTCCopyrightNotice]) ?? xmp("dc:rights") { v["copyright"] = s }
        else if let m = md { v["copyright"] = m.copyrightPrefix + " " + String(info.docDate.prefix(4)) }
        if let s = str(iptc[kCGImagePropertyIPTCCity]) ?? xmp("photoshop:City") ?? md?.city { v["city"] = s }
        if let s = str(iptc[kCGImagePropertyIPTCProvinceState]) ?? xmp("photoshop:State") ?? md?.state { v["state"] = s }
        if let s = str(iptc[kCGImagePropertyIPTCCountryPrimaryLocationName]) ?? xmp("photoshop:Country") ?? md?.country { v["country"] = s }
        let kw = (iptc[kCGImagePropertyIPTCKeywords] as? [String]) ?? xmpStrings("dc:subject")
        if !kw.isEmpty { v["keywords"] = kw.joined(separator: ", ") }
        if !info.ratingMissing, info.rating > 0 { v["rating"] = String(repeating: "★", count: min(5, info.rating)) }
        if !info.label.isEmpty { v["label"] = info.label }

        // Job
        if let c = ctx {
            if !c.job.isEmpty { v["job"] = c.job }
            if !c.category.isEmpty { v["category"] = c.category }
            if !c.caption.isEmpty { v["jobCaption"] = c.caption }
        }
        return v
    }
}
