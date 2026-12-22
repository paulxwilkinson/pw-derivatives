import Foundation
import AppKit

// Places watermarks on an output image.
//
// Image watermarks: either "classic" (exactly as PW_Derivatives_2023.jsx: scale about its own size,
// centre at (W/2 + offsetX, H − offsetFromBottom)) or "grid" (corner/edge/centre anchor with margins
// and size as a % of the image's short side).
// Text watermarks: always grid-placed; the text is built from {tokens} and drawn at a size that is
// a % of the short side, so it looks the same on every output size.
// Landscape / portrait / panoramic is decided from the full-resolution proportions.

enum Watermarker {
    static func placement(_ spec: WatermarkSpec, fullWidth: Int, fullHeight: Int) -> (scale: Double, offsetFromBottom: Double) {
        let tall = fullHeight > fullWidth
        var offB = tall ? (spec.offsetFromBottomTall ?? spec.offsetFromBottom) : spec.offsetFromBottom
        var scale = spec.scalePercent
        if let vw = spec.veryWide {
            let ratio = Double(fullHeight) / Double(fullWidth)
            if ratio < vw.belowRatio {
                scale = ratio * vw.scaleFromRatio
                offB += vw.offsetFromBottomAdjust
            }
        }
        return (scale, offB)
    }

    static func shape(_ spec: WatermarkSpec, fullWidth: Int, fullHeight: Int) -> ImageShape {
        ImageShape.of(width: fullWidth, height: fullHeight, panoRatio: spec.effectivePanoRatio)
    }

    static func gridPlacement(_ spec: WatermarkSpec, fullWidth: Int, fullHeight: Int) -> GridPlacement {
        spec.gridFor(shape(spec, fullWidth: fullWidth, fullHeight: fullHeight), tall: fullHeight > fullWidth)
    }

    static func gridOrigin(_ g: GridPlacement, w lw: Int, h lh: Int, W: Int, H: Int) -> (Int, Int) {
        let short = Double(min(W, H))
        let mx = short * g.marginX / 100, my = short * g.marginY / 100
        let x: Double = g.anchor.column == 0 ? mx : (g.anchor.column == 1 ? Double(W - lw) / 2 : Double(W - lw) - mx)
        let y: Double = g.anchor.row == 0 ? my : (g.anchor.row == 1 ? Double(H - lh) / 2 : Double(H - lh) - my)
        return (Int(x.rounded()), Int(y.rounded()))
    }

    /// Where the mark goes on an image of width×height (shared by the derivatives and the previews).
    /// `preSized`: the mark is already drawn at its final size (text marks).
    static func frame(markWidth mw: Int, markHeight mh: Int, spec: WatermarkSpec,
                      width W: Int, height H: Int, fullWidth: Int, fullHeight: Int,
                      preSized: Bool = false) -> (x: Int, y: Int, w: Int, h: Int) {
        if spec.isGrid || spec.isText {
            let g = gridPlacement(spec, fullWidth: fullWidth, fullHeight: fullHeight)
            var lw = mw, lh = mh
            if !preSized {
                let short = Double(min(W, H))
                lw = max(1, Int((short * g.sizePercent / 100).rounded()))
                lh = max(1, Int((Double(lw) * Double(mh) / Double(max(mw, 1))).rounded()))
            }
            let (x, y) = gridOrigin(g, w: lw, h: lh, W: W, H: H)
            return (x, y, lw, lh)
        }
        let (scale, offB) = placement(spec, fullWidth: fullWidth, fullHeight: fullHeight)
        let lw = max(1, Int((Double(mw) * scale / 100).rounded()))
        let lh = max(1, Int((Double(mh) * scale / 100).rounded()))
        let cx = Double(W) / 2 + spec.offsetFromCentreX
        let cy = Double(H) - offB
        return (Int((cx - Double(lw) / 2).rounded()), Int((cy - Double(lh) / 2).rounded()), lw, lh)
    }

    /// Blends a premultiplied mark onto the image at (x0, y0).
    static func blend(_ m: RGBAFloatImage, x0: Int, y0: Int, opacity: Double, onto img: RGBImage) -> RGBImage {
        let lw = m.width, lh = m.height
        let op = Float(opacity)
        var out = img
        out.pixels.withUnsafeMutableBufferPointer { p in
            for y in 0..<lh {
                let iy = y0 + y
                if iy < 0 || iy >= img.height { continue }
                for x in 0..<lw {
                    let ix = x0 + x
                    if ix < 0 || ix >= img.width { continue }
                    let s = (y * lw + x) * 4
                    let a = m.pixels[s + 3] / 255 * op
                    if a <= 0 { continue }
                    let d = (iy * img.width + ix) * 3
                    for c in 0..<3 {
                        let base = Float(p[d + c])
                        let v = base * (1 - a) + m.pixels[s + c] * op      // premultiplied colour
                        p[d + c] = UInt8(max(0, min(255, v.rounded(.toNearestOrEven))))
                    }
                }
            }
        }
        return out
    }

    static func apply(_ mark: RGBAFloatImage, spec: WatermarkSpec, to img: RGBImage,
                      fullWidth: Int, fullHeight: Int) -> RGBImage {
        let f = frame(markWidth: mark.width, markHeight: mark.height, spec: spec,
                      width: img.width, height: img.height, fullWidth: fullWidth, fullHeight: fullHeight)
        let m = Resample.resize(mark, toWidth: f.w, toHeight: f.h)
        return blend(m, x0: f.x, y0: f.y, opacity: spec.opacityPercent / 100, onto: img)
    }

    // MARK: text watermarks

    /// The text mark drawn for an image of W×H (whose full-size proportions are fullWidth×fullHeight).
    static func textMark(_ spec: WatermarkSpec, values: [String: String], width W: Int, height H: Int,
                         fullWidth: Int, fullHeight: Int) -> RGBAFloatImage? {
        guard let style = spec.text else { return nil }
        let tall = fullHeight > fullWidth
        let sh = shape(spec, fullWidth: fullWidth, fullHeight: fullHeight)
        let g = spec.gridFor(sh, tall: tall)
        let text = TextMark.expand(style.template(for: sh, tall: tall), values: values,
                                   missing: style.missing, dropEmptyLines: style.dropEmptyLines)
        let fontPx = Double(min(W, H)) * g.sizePercent / 100
        return TextMark.render(text, style: style, fontPx: fontPx)
    }

    static func applyText(_ spec: WatermarkSpec, values: [String: String], to img: RGBImage,
                          fullWidth: Int, fullHeight: Int) -> RGBImage {
        guard let m = textMark(spec, values: values, width: img.width, height: img.height,
                               fullWidth: fullWidth, fullHeight: fullHeight) else { return img }
        let f = frame(markWidth: m.width, markHeight: m.height, spec: spec, width: img.width, height: img.height,
                      fullWidth: fullWidth, fullHeight: fullHeight, preSized: true)
        return blend(m, x0: f.x, y0: f.y, opacity: spec.opacityPercent / 100, onto: img)
    }
}

enum TextMark {
    static let tokenPattern = try! NSRegularExpression(pattern: "\\{([A-Za-z0-9_]+)\\}")

    /// Fills in {tokens}. A line whose tokens all came up empty is left out when dropEmptyLines is on.
    static func expand(_ template: String, values: [String: String], missing: String, dropEmptyLines: Bool) -> String {
        var lines: [String] = []
        for line in template.components(separatedBy: "\n") {
            let ns = line as NSString
            let matches = tokenPattern.matches(in: line, range: NSRange(location: 0, length: ns.length))
            var result = ""
            var last = 0
            var found = 0
            for m in matches {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let key = ns.substring(with: m.range(at: 1))
                if let v = values[key], !v.isEmpty { result += v; found += 1 } else { result += missing }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            if dropEmptyLines && !matches.isEmpty && found == 0 { continue }
            lines.append(result)
        }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func colour(_ hex: String, alpha: CGFloat = 1) -> NSColor {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        var v: UInt64 = 0xFFFFFF
        if h.count == 6 { _ = Scanner(string: h).scanHexInt64(&v) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }

    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        func b(_ v: CGFloat) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
        return String(format: "%02X%02X%02X", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
    }

    static func font(family: String, size: CGFloat, bold: Bool) -> NSFont {
        var desc = NSFontDescriptor(fontAttributes: [.family: family])
        if bold { desc = desc.withSymbolicTraits(.bold) }
        return NSFont(descriptor: desc, size: size) ?? NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    /// Draws the text (with optional shadow and background box) as a premultiplied RGBA mark.
    static func render(_ text: String, style: TextMarkStyle, fontPx: Double) -> RGBAFloatImage? {
        guard !text.isEmpty, fontPx >= 1 else { return nil }
        let size = CGFloat(fontPx)
        let para = NSMutableParagraphStyle()
        para.alignment = style.align == .left ? .left : (style.align == .centre ? .center : .right)
        para.lineHeightMultiple = CGFloat(style.lineSpacing)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font(family: style.fontFamily, size: size, bold: style.bold),
            .foregroundColor: colour(style.colourHex),
            .paragraphStyle: para,
        ]
        if style.shadow {
            let sh = NSShadow()
            sh.shadowColor = NSColor(white: 0, alpha: 0.6)
            sh.shadowOffset = NSSize(width: 0, height: -size * 0.06)
            sh.shadowBlurRadius = size * 0.15
            attrs[.shadow] = sh
        }
        let s = NSAttributedString(string: text, attributes: attrs)
        let bounds = s.boundingRect(with: NSSize(width: 100_000, height: 100_000),
                                    options: [.usesLineFragmentOrigin, .usesFontLeading])
        let pad = style.box ? size * CGFloat(style.boxPadding) : (style.shadow ? size * 0.3 : 1)
        let w = Int((bounds.width + 2 * pad).rounded(.up)), h = Int((bounds.height + 2 * pad).rounded(.up))
        guard w > 0, h > 0, w < 30000, h < 30000 else { return nil }

        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: Imaging.srgbSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            if style.box {
                ctx.setFillColor(colour(style.boxColourHex, alpha: CGFloat(style.boxOpacity / 100)).cgColor)
                let r = min(size * 0.3, CGFloat(w) / 2, CGFloat(h) / 2)
                ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h),
                                   cornerWidth: r, cornerHeight: r, transform: nil))
                ctx.fillPath()
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            s.draw(with: NSRect(x: pad, y: pad, width: bounds.width, height: bounds.height),
                   options: [.usesLineFragmentOrigin, .usesFontLeading])
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard ok else { return nil }
        var px = [Float](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h * 4) { px[i] = Float(buf[i]) }
        return RGBAFloatImage(width: w, height: h, pixels: px)
    }
}
