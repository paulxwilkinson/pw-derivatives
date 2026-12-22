import Foundation

// MARK: - Recipe model
//
// A recipe is a list of outputs. Each output is one JPEG size/quality/watermark
// combination, written to one or more destination folders when its conditions hold.
// The default recipe reproduces PW_Derivatives_2023.jsx exactly.

enum Predicate: String, Codable, CaseIterable, Identifiable, Hashable {
    case jobFolder      // source sits under a dated job folder (e.g. "261003 Smith")
    case brandFolder    // source sits under ~/<x>/Brand/…  (Keepers)
    case fiveStars      // xmp:Rating == 5
    case blueLabel      // xmp:Label == "Blue"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .jobFolder: return "Job folder"
        case .brandFolder: return "Brand folder"
        case .fiveStars: return "5 stars"
        case .blueLabel: return "Blue label"
        }
    }
}

struct Destination: Codable, Hashable, Identifiable {
    var id = UUID()
    var template: String            // folder path with {tokens}
    var keepNewest: Int? = nil      // prune folder to newest N files

    init(_ template: String, keepNewest: Int? = nil) {
        self.template = template
        self.keepNewest = keepNewest
    }
}

struct VeryWideRule: Codable, Hashable {
    var belowRatio: Double = 0.8        // applies when height/width is below this
    var scaleFromRatio: Double = 120    // scale % = (height/width) × this
    var offsetFromBottomAdjust: Double = -150
}

enum WatermarkMode: String, Codable, Hashable { case classic, grid }

enum Anchor: String, Codable, CaseIterable, Identifiable, Hashable {
    case topLeft, topCentre, topRight, middleLeft, centre, middleRight, bottomLeft, bottomCentre, bottomRight
    var id: String { rawValue }
    var column: Int { [0, 1, 2, 0, 1, 2, 0, 1, 2][Anchor.allCases.firstIndex(of: self)!] }
    var row: Int { [0, 0, 0, 1, 1, 1, 2, 2, 2][Anchor.allCases.firstIndex(of: self)!] }
    static func at(row: Int, column: Int) -> Anchor { Anchor.allCases[row * 3 + column] }
    var label: String {
        ["Top left", "Top centre", "Top right", "Middle left", "Centre", "Middle right",
         "Bottom left", "Bottom centre", "Bottom right"][Anchor.allCases.firstIndex(of: self)!]
    }
}

// Grid placement: all distances are a percentage of the image's SHORT side,
// so a mark looks the same on landscapes, portraits and squares at any size.
struct GridPlacement: Codable, Hashable {
    var anchor: Anchor = .bottomRight
    var marginX: Double = 4         // % of short side from the left/right edge (ignored for centre column)
    var marginY: Double = 4         // % of short side from the top/bottom edge (ignored for middle row)
    var sizePercent: Double = 40    // mark width as % of short side
}

enum MarkKind: String, Codable, Hashable { case image, text }

enum TextAlign: String, Codable, CaseIterable, Identifiable, Hashable {
    case left, centre, right
    var id: String { rawValue }
    var label: String { self == .left ? "Left" : (self == .centre ? "Centre" : "Right") }
}

/// Landscape, portrait or panoramic — decided from the full-size image's proportions.
enum ImageShape: String, CaseIterable, Identifiable, Hashable {
    case landscape, portrait, pano
    var id: String { rawValue }
    var label: String {
        switch self {
        case .landscape: return "Landscape"
        case .portrait: return "Portrait"
        case .pano: return "Panoramic"
        }
    }
    static func of(width: Int, height: Int, panoRatio: Double) -> ImageShape {
        let long = Double(max(width, height)), short = Double(max(1, min(width, height)))
        if long / short >= panoRatio { return .pano }
        return height > width ? .portrait : .landscape
    }
}

/// A text watermark built from a template of {tokens} — the same token names as the
/// MPP "Copy EXIF Data" Lightroom plugin, plus a few extras (job, rating, copyright …).
struct TextMarkStyle: Codable, Hashable {
    var template = "{cameraModel} · {lens}\n{exposure} · {isoSpeedRating} · {focalLength}"
    var templatePortrait: String? = nil     // nil = same wording as landscape
    var templatePano: String? = nil
    var fontFamily = "Helvetica Neue"
    var bold = false
    var colourHex = "FFFFFF"
    var align: TextAlign = .left
    var lineSpacing = 1.1
    var shadow = true
    var box = false
    var boxColourHex = "000000"
    var boxOpacity = 45.0
    var boxPadding = 0.6                    // × text size
    var missing = "N/A"
    var dropEmptyLines = true

    func template(for shape: ImageShape, tall: Bool) -> String {
        switch shape {
        case .landscape: return template
        case .portrait: return templatePortrait ?? template
        case .pano: return templatePano ?? (tall ? templatePortrait : nil) ?? template
        }
    }
}

struct WatermarkSpec: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var file: String                    // path with {tokens}; PSD/PNG/TIFF, trimmed to visible pixels
    var scalePercent: Double
    var opacityPercent: Double
    var offsetFromCentreX: Double       // centre of mark = image centre + this (px, + right)
    var offsetFromBottom: Double        // centre of mark = image bottom − this (px)
    var offsetFromBottomTall: Double? = nil   // used instead when the image is taller than wide
    var veryWide: VeryWideRule? = nil
    // Grid mode (nil mode = classic, which matches PW_Derivatives_2023.jsx)
    var mode: WatermarkMode? = nil
    var grid: GridPlacement? = nil
    var gridPortrait: GridPlacement? = nil      // optional separate placement for portrait images
    var gridPano: GridPlacement? = nil          // optional separate placement for panoramic images
    var panoRatio: Double? = nil                // long ÷ short at or above which an image counts as panoramic (default 1.8)
    // Text watermarks (kind == .text): always grid-placed; sizePercent = text size as % of the short side
    var kind: MarkKind? = nil
    var text: TextMarkStyle? = nil

    var isGrid: Bool { mode == .grid }
    var isText: Bool { kind == .text }
    var effectivePanoRatio: Double { panoRatio ?? 1.8 }

    func gridFor(_ shape: ImageShape, tall: Bool) -> GridPlacement {
        switch shape {
        case .landscape: return grid ?? GridPlacement()
        case .portrait: return gridPortrait ?? grid ?? GridPlacement()
        case .pano: return gridPano ?? (tall ? gridPortrait : nil) ?? grid ?? GridPlacement()
        }
    }

    static func newText() -> WatermarkSpec {
        var w = WatermarkSpec(name: "Shooting data", file: "", scalePercent: 100, opacityPercent: 90,
                              offsetFromCentreX: 0, offsetFromBottom: 0)
        w.kind = .text
        w.mode = .grid
        w.text = TextMarkStyle()
        w.grid = GridPlacement(anchor: .bottomLeft, marginX: 3, marginY: 3, sizePercent: 2.2)
        return w
    }
}

struct OutputSpec: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var longEdge: Int?                  // nil = full size
    var quality: Int                    // Photoshop 0–12
    var watermarkID: UUID? = nil        // (older single-watermark setting; still honoured)
    var watermarkIDs: [UUID]? = nil     // every watermark on this output, in drawing order
    var when: [Predicate] = []          // all must hold; empty = always
    var destinations: [Destination]

    var markIDs: [UUID] {
        var ids = watermarkIDs ?? []
        if let w = watermarkID, !ids.contains(w) { ids.insert(w, at: 0) }
        return ids
    }
}

struct SuffixRule: Codable, Hashable, Identifiable {
    var id = UUID()
    var when: [Predicate]
    var suffix: String
}

struct MetadataSpec: Codable, Hashable {
    var author = "Paul Wilkinson"
    var authorPosition = "Photographer"
    var captionWriter = "Paul Wilkinson"
    var city = "Haddenham"
    var state = "Bucks"
    var country = "UK"
    var website = "http://www.paulwilkinsonphotography.co.uk/"
    var copyrightPrefix = "Copyright (c) Paul Wilkinson"
    var addKeywords = true              // caption, tone, daylight, lightness, hex, orientation, season
}

struct Recipe: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var outputs: [OutputSpec]
    var watermarks: [WatermarkSpec]
    var suffixes: [SuffixRule]
    var metadata = MetadataSpec()
    var deleteTempSources = true
    var tempFolderName = "TIFFs_Temp"
    var extensionUppercase = true
}

struct RecipeBook: Codable {
    var version = 1
    var recipes: [Recipe]
}

// MARK: - Default recipe (PW_Derivatives_2023.jsx)

extension Recipe {
    static func pwDerivatives() -> Recipe {
        // PNGs flattened from the brand PSDs (macOS's PSD reader ignores their layer masks)
        let wm = "{dropbox}/Paul Wilkinson/All Our Documents/21. AI Development/Photoshop Addons/PW Derivatives/Watermarks"
        let sig = WatermarkSpec(
            name: "Signature",
            file: "\(wm)/Signature.png",
            scalePercent: 75, opacityPercent: 75,
            offsetFromCentreX: -50, offsetFromBottom: 280, offsetFromBottomTall: 180,
            veryWide: VeryWideRule())
        let initials = WatermarkSpec(
            name: "Initials",
            file: "\(wm)/Initials.png",
            scalePercent: 60, opacityPercent: 75,
            offsetFromCentreX: -200, offsetFromBottom: 100)

        let job = "{jobPath}/{job} - All JPGs/{job}"
        let pi = "{dropbox}/Portfolio Images Ready To Use/Images"

        var outs: [OutputSpec] = []
        // Job folders
        outs.append(OutputSpec(name: "Fullsize", longEdge: nil, quality: 9, when: [.jobFolder],
                               destinations: [Destination("\(job) - All JPGs Fullsize")]))
        outs.append(OutputSpec(name: "Fullsize Heroes", longEdge: nil, quality: 9, when: [.jobFolder, .fiveStars],
                               destinations: [Destination("\(job) - Heroes Fullsize"),
                                              Destination("\(pi)/0. All Heroes By Job/{category}/HIGH RES/{job} Heroes Fullsize")]))
        outs.append(OutputSpec(name: "2500px Unbranded", longEdge: 2500, quality: 10, when: [.jobFolder],
                               destinations: [Destination("\(job) - All JPGs 2500px Unbranded")]))
        outs.append(OutputSpec(name: "2500px Heroes", longEdge: 2500, quality: 10, when: [.jobFolder, .fiveStars],
                               destinations: [Destination("\(job) - Heroes 2500px Unbranded"),
                                              Destination("\(pi)/0. All Heroes By Job/{category}/MID RES/{job} Heroes 2500px Unbranded"),
                                              Destination("\(pi)/2. All Heroes By Type/{category}/{category} - Heroes 2500px Unbranded"),
                                              Destination("\(pi)/1. Recent Heroes", keepNewest: 1000)]))
        outs.append(OutputSpec(name: "2500px Preferred", longEdge: 2500, quality: 10, when: [.jobFolder, .blueLabel],
                               destinations: [Destination("\(job) - All JPGs 2500px Pref Unbranded")]))
        outs.append(OutputSpec(name: "1800px Branded", longEdge: 1800, quality: 6, watermarkID: sig.id, when: [.jobFolder],
                               destinations: [Destination("\(job) - All JPGs 1800px Branded")]))
        outs.append(OutputSpec(name: "1800px Branded Heroes", longEdge: 1800, quality: 6, watermarkID: sig.id, when: [.jobFolder, .fiveStars],
                               destinations: [Destination("\(job) - Heroes 1800px Branded"),
                                              Destination("\(pi)/0. All Heroes By Job/{category}/BRANDED/{job} Heroes 1800px Branded")]))
        outs.append(OutputSpec(name: "2500px Preferred Branded", longEdge: 2500, quality: 9, watermarkID: initials.id, when: [.jobFolder, .blueLabel],
                               destinations: [Destination("\(job) - All JPGs 2500px Pref Branded")]))
        // Brand folder (Keepers)
        outs.append(OutputSpec(name: "Keepers Fullsize", longEdge: nil, quality: 9, when: [.brandFolder],
                               destinations: [Destination("\(pi)/3. All Keepers/All Keepers - Fullsize"),
                                              Destination("\(pi)/4. Keepers By Type/{category}/{category} - Fullsize"),
                                              Destination("\(pi)/5. Keepers By SubType/{job}/{job} - Fullsize")]))
        outs.append(OutputSpec(name: "Keepers 2500px", longEdge: 2500, quality: 10, when: [.brandFolder],
                               destinations: [Destination("\(pi)/3. All Keepers/All Keepers 2500px Unbranded"),
                                              Destination("\(pi)/4. Keepers By Type/{category}/{category} - 2500px Unbranded"),
                                              Destination("\(pi)/5. Keepers By SubType/{job}/{job} - 2500px Unbranded"),
                                              Destination("\(pi)/15. Recent Keepers", keepNewest: 1000)]))
        outs.append(OutputSpec(name: "Keepers 1800px Branded", longEdge: 1800, quality: 6, watermarkID: sig.id, when: [.brandFolder],
                               destinations: [Destination("\(pi)/3. All Keepers/All Keepers 1800px Branded"),
                                              Destination("\(pi)/4. Keepers By Type/{category}/{category} - 1800px Branded"),
                                              Destination("\(pi)/5. Keepers By SubType/{job}/{job} - 1800px Branded")]))

        return Recipe(
            name: "PW Derivatives",
            outputs: outs,
            watermarks: [sig, initials],
            suffixes: [SuffixRule(when: [.brandFolder], suffix: "_K"),
                       SuffixRule(when: [.jobFolder, .fiveStars], suffix: "_PW")])
    }
}
