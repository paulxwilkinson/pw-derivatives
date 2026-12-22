import Foundation
import CoreGraphics
import ImageIO

// 8-bit interleaved RGB image (flattened, sRGB).
struct RGBImage {
    var width: Int
    var height: Int
    var pixels: [UInt8]     // width*height*3

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width; self.height = height; self.pixels = pixels
    }
}

// Premultiplied float RGBA, used for watermarks.
struct RGBAFloatImage {
    var width: Int
    var height: Int
    var pixels: [Float]     // width*height*4, premultiplied, 0…255
}

enum ImagingError: LocalizedError {
    case cannotOpen(String), cannotDecode(String), cannotWrite(String)
    var errorDescription: String? {
        switch self {
        case .cannotOpen(let s): return "Can't open \(s)"
        case .cannotDecode(let s): return "Can't read the image in \(s)"
        case .cannotWrite(let s): return "Can't write \(s)"
        }
    }
}

enum Imaging {
    // The exact sRGB IEC61966-2.1 profile Photoshop embeds (bundled resource).
    static let srgbProfileData: Data = {
        if let url = Bundle.main.url(forResource: "sRGB IEC61966-2.1", withExtension: "icc"),
           let d = try? Data(contentsOf: url) { return d }
        return (CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data?) ?? Data()
    }()

    static let srgbSpace: CGColorSpace = {
        CGColorSpace(iccData: srgbProfileData as CFData) ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }()

    static func isSRGB(_ space: CGColorSpace?) -> Bool {
        guard let space = space else { return false }
        if let n = space.name as String?, n.contains("SRGB") || n.contains("sRGB") { return true }
        if let icc = space.copyICCData() as Data? {
            // profile description lives in the 'desc' tag; a plain search is enough to spot sRGB
            if let s = String(data: icc, encoding: .isoLatin1), s.contains("sRGB") { return true }
        }
        return false
    }

    /// Flattened composite, converted to sRGB (Relative Colorimetric) if it isn't sRGB already.
    /// Transparent areas flatten onto white, as Photoshop's Flatten does.
    static func loadFlattened(_ url: URL) throws -> (RGBImage, convertedProfile: Bool) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw ImagingError.cannotOpen(url.lastPathComponent)
        }
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw ImagingError.cannotDecode(url.lastPathComponent)
        }
        let sourceIsSRGB = isSRGB(cg.colorSpace)
        // Draw in the source's own space when it's sRGB, so nothing is re-converted.
        let space: CGColorSpace = (sourceIsSRGB && cg.colorSpace?.model == .rgb) ? cg.colorSpace! : srgbSpace
        let w = cg.width, h = cg.height
        var rgbx = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = rgbx.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.setRenderingIntent(.relativeColorimetric)
            ctx.interpolationQuality = .none
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { throw ImagingError.cannotDecode(url.lastPathComponent) }
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        rgbx.withUnsafeBufferPointer { s in
            rgb.withUnsafeMutableBufferPointer { d in
                var j = 0
                for i in stride(from: 0, to: w * h * 4, by: 4) {
                    d[j] = s[i]; d[j + 1] = s[i + 1]; d[j + 2] = s[i + 2]; j += 3
                }
            }
        }
        return (RGBImage(width: w, height: h, pixels: rgb), !sourceIsSRGB)
    }

    /// Loads a watermark file as premultiplied RGBA, trimmed to its visible pixels.
    static func loadWatermark(_ url: URL) throws -> RGBAFloatImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ImagingError.cannotOpen(url.lastPathComponent)
        }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: w * 4, space: srgbSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.interpolationQuality = .none
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        // trim to alpha > 0
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where rgba[(y * w + x) * 4 + 3] > 0 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        }
        if maxX < 0 { throw ImagingError.cannotDecode("\(url.lastPathComponent) (it has no visible pixels)") }
        let tw = maxX - minX + 1, th = maxY - minY + 1
        var out = [Float](repeating: 0, count: tw * th * 4)
        for y in 0..<th {
            for x in 0..<tw {
                let s = ((y + minY) * w + (x + minX)) * 4, d = (y * tw + x) * 4
                out[d] = Float(rgba[s]); out[d + 1] = Float(rgba[s + 1])
                out[d + 2] = Float(rgba[s + 2]); out[d + 3] = Float(rgba[s + 3])
            }
        }
        return RGBAFloatImage(width: tw, height: th, pixels: out)
    }

    // MARK: Average colour (Photoshop's Average filter + colour sampler)

    static func averageRGB(_ img: RGBImage) -> (Int, Int, Int) {
        var r = 0.0, g = 0.0, b = 0.0
        let n = img.width * img.height
        img.pixels.withUnsafeBufferPointer { p in
            // sum per row in integers to keep it fast and exact
            for y in 0..<img.height {
                var rr = 0, gg = 0, bb = 0
                var i = y * img.width * 3
                for _ in 0..<img.width {
                    rr += Int(p[i]); gg += Int(p[i + 1]); bb += Int(p[i + 2]); i += 3
                }
                r += Double(rr); g += Double(gg); b += Double(bb)
            }
        }
        func rnd(_ v: Double) -> Int { Int((v / Double(n)).rounded(.toNearestOrEven)) }
        return (rnd(r), rnd(g), rnd(b))
    }

    static func labL(_ rgb: (Int, Int, Int)) -> Int {
        func lin(_ v: Int) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = lin(rgb.0), g = lin(rgb.1), b = lin(rgb.2)
        let Y = 0.2225045 * r + 0.7168786 * g + 0.0606169 * b     // sRGB → XYZ (D50, Bradford)
        let f = Y > 216.0 / 24389.0 ? pow(Y, 1.0 / 3.0) : (24389.0 / 27.0 * Y + 16) / 116
        return Int((116 * f - 16).rounded(.toNearestOrEven))
    }

    static func hex(_ rgb: (Int, Int, Int)) -> String {
        String(format: "%02X%02X%02X", rgb.0, rgb.1, rgb.2)
    }
}
