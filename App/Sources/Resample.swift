import Foundation

// Bicubic (Catmull-Rom, a = −0.5), antialiased: the kernel widens by the reduction
// factor. Measured against Photoshop's "Bicubic Automatic" downsizing on job 261003,
// it matches to within Photoshop's own JPEG noise. Float throughout, rounded once.

enum Resample {
    private struct Taps { var start: Int; var weights: [Float] }

    private static func cubic(_ x: Double) -> Double {
        let a = -0.5, t = abs(x)
        if t < 1 { return (a + 2) * t * t * t - (a + 3) * t * t + 1 }
        if t < 2 { return a * t * t * t - 5 * a * t * t + 8 * a * t - 4 * a }
        return 0
    }

    private static func taps(inSize: Int, outSize: Int) -> [Taps] {
        let scale = Double(inSize) / Double(outSize)
        let fs = max(scale, 1.0)
        let support = 2.0 * fs
        var result: [Taps] = []
        result.reserveCapacity(outSize)
        for i in 0..<outSize {
            let centre = (Double(i) + 0.5) * scale
            var lo = Int((centre - support + 0.5).rounded(.down))
            var hi = Int((centre + support + 0.5).rounded(.down))
            lo = max(lo, 0); hi = min(hi, inSize)
            var w = [Float](); w.reserveCapacity(max(hi - lo, 1))
            var sum = 0.0
            for x in lo..<max(hi, lo + 1) {
                let v = cubic((Double(x) - centre + 0.5) / fs)
                w.append(Float(v)); sum += v
            }
            if sum != 0 { for k in 0..<w.count { w[k] = Float(Double(w[k]) / sum) } }
            result.append(Taps(start: lo, weights: w))
        }
        return result
    }

    /// Output size for "long edge = n", matching Photoshop's resizeImage(w, h*n/w).
    static func size(forLongEdge n: Int, width: Int, height: Int) -> (Int, Int) {
        if width > height {
            return (n, Int((Double(height) * Double(n) / Double(width)).rounded()))
        } else {
            return (Int((Double(width) * Double(n) / Double(height)).rounded()), n)
        }
    }

    /// Generic separable resize over `channels` interleaved float channels.
    static func resizeFloat(_ src: [Float], width: Int, height: Int, channels: Int,
                            toWidth ow: Int, toHeight oh: Int) -> [Float] {
        let tx = taps(inSize: width, outSize: ow)
        let ty = taps(inSize: height, outSize: oh)
        // horizontal pass: height × ow
        var mid = [Float](repeating: 0, count: height * ow * channels)
        src.withUnsafeBufferPointer { s in
            mid.withUnsafeMutableBufferPointer { m in
                let mp = m.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let rowIn = y * width * channels, rowOut = y * ow * channels
                    for x in 0..<ow {
                        let t = tx[x]
                        for c in 0..<channels {
                            var acc: Float = 0
                            var idx = rowIn + t.start * channels + c
                            for w in t.weights { acc += w * s[idx]; idx += channels }
                            mp[rowOut + x * channels + c] = acc
                        }
                    }
                }
            }
        }
        // vertical pass: oh × ow
        var out = [Float](repeating: 0, count: oh * ow * channels)
        mid.withUnsafeBufferPointer { m in
            out.withUnsafeMutableBufferPointer { o in
                let op = o.baseAddress!
                let rowLen = ow * channels
                DispatchQueue.concurrentPerform(iterations: oh) { y in
                    let t = ty[y]
                    let dst = y * rowLen
                    for k in 0..<rowLen { op[dst + k] = 0 }
                    var srcRow = t.start * rowLen
                    for w in t.weights {
                        for k in 0..<rowLen { op[dst + k] += w * m[srcRow + k] }
                        srcRow += rowLen
                    }
                }
            }
        }
        return out
    }

    static func resize(_ img: RGBImage, toWidth ow: Int, toHeight oh: Int) -> RGBImage {
        if ow == img.width && oh == img.height { return img }
        let width = img.width, height = img.height, channels = 3
        let tx = taps(inSize: width, outSize: ow)
        let ty = taps(inSize: height, outSize: oh)
        // horizontal pass straight from the 8-bit pixels (avoids a full-size float copy)
        var mid = [Float](repeating: 0, count: height * ow * channels)
        img.pixels.withUnsafeBufferPointer { s in
            mid.withUnsafeMutableBufferPointer { m in
                let mp = m.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let rowIn = y * width * channels, rowOut = y * ow * channels
                    for x in 0..<ow {
                        let t = tx[x]
                        var a0: Float = 0, a1: Float = 0, a2: Float = 0
                        var idx = rowIn + t.start * channels
                        for w in t.weights {
                            a0 += w * Float(s[idx]); a1 += w * Float(s[idx + 1]); a2 += w * Float(s[idx + 2])
                            idx += channels
                        }
                        mp[rowOut + x * 3] = a0; mp[rowOut + x * 3 + 1] = a1; mp[rowOut + x * 3 + 2] = a2
                    }
                }
            }
        }
        var px = [UInt8](repeating: 0, count: oh * ow * channels)
        mid.withUnsafeBufferPointer { m in
            px.withUnsafeMutableBufferPointer { o in
                let op = o.baseAddress!
                let rowLen = ow * channels
                DispatchQueue.concurrentPerform(iterations: oh) { y in
                    let t = ty[y]
                    var acc = [Float](repeating: 0, count: rowLen)
                    var srcRow = t.start * rowLen
                    for w in t.weights {
                        for k in 0..<rowLen { acc[k] += w * m[srcRow + k] }
                        srcRow += rowLen
                    }
                    let dst = y * rowLen
                    for k in 0..<rowLen { op[dst + k] = UInt8(max(0, min(255, acc[k].rounded(.toNearestOrEven)))) }
                }
            }
        }
        return RGBImage(width: ow, height: oh, pixels: px)
    }

    static func resize(_ img: RGBAFloatImage, toWidth ow: Int, toHeight oh: Int) -> RGBAFloatImage {
        if ow == img.width && oh == img.height { return img }
        var r = resizeFloat(img.pixels, width: img.width, height: img.height, channels: 4, toWidth: ow, toHeight: oh)
        for i in 0..<r.count { r[i] = max(0, min(255, r[i])) }
        return RGBAFloatImage(width: ow, height: oh, pixels: r)
    }
}
