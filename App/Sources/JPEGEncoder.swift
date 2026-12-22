import Foundation

// Baseline JPEG encoder using Photoshop's own quantisation tables.
// Photoshop quality ≤ 6 → 4:2:0 chroma sampling, 7–12 → 4:4:4 (as measured).

enum QuantTables {
    // Captured from Photoshop 2026 JPEGs, in file (zig-zag) order: (luma, chroma).
    static let photoshop: [Int: ([UInt8], [UInt8])] = [
        6: ([8, 6, 6, 9, 6, 9, 14, 8, 8, 14, 17, 13, 11, 13, 17, 21, 18, 17, 17, 18, 21, 28, 23, 23, 23, 23, 23, 28, 17, 12, 12, 12, 12, 12, 12, 17, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12],
            [9, 9, 9, 11, 10, 11, 18, 11, 11, 18, 20, 14, 14, 14, 20, 20, 14, 14, 14, 14, 20, 17, 12, 12, 12, 12, 12, 17, 17, 12, 12, 12, 12, 12, 12, 17, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12]),
        9: ([4, 3, 3, 4, 3, 4, 7, 4, 4, 7, 9, 7, 5, 7, 9, 11, 9, 9, 9, 9, 11, 14, 12, 12, 12, 12, 12, 14, 17, 12, 12, 12, 12, 12, 12, 17, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12],
            [4, 6, 6, 12, 8, 12, 22, 12, 12, 22, 20, 14, 14, 14, 20, 20, 14, 14, 14, 14, 20, 17, 12, 12, 12, 12, 12, 17, 17, 12, 12, 12, 12, 12, 12, 17, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12]),
        10: ([2, 2, 2, 3, 2, 3, 4, 2, 2, 4, 5, 4, 3, 4, 5, 6, 5, 5, 5, 5, 6, 8, 7, 7, 7, 7, 7, 8, 11, 9, 9, 9, 9, 9, 9, 11, 11, 11, 11, 11, 11, 11, 11, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12],
             [3, 3, 3, 7, 4, 7, 13, 7, 7, 13, 15, 13, 13, 13, 15, 15, 14, 14, 14, 14, 15, 15, 12, 12, 12, 12, 12, 15, 15, 12, 12, 12, 12, 12, 12, 15, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12]),
    ]

    static func hasExact(_ q: Int) -> Bool { photoshop[q] != nil }

    // Standard IJG tables (natural order), scaled — used only for qualities not yet captured.
    private static let stdLuma: [Int] = [16,11,10,16,24,40,51,61, 12,12,14,19,26,58,60,55, 14,13,16,24,40,57,69,56, 14,17,22,29,51,87,80,62,
                                         18,22,37,56,68,109,103,77, 24,35,55,64,81,104,113,92, 49,64,78,87,103,121,120,101, 72,92,95,98,112,100,103,99]
    private static let stdChroma: [Int] = [17,18,24,47,99,99,99,99, 18,21,26,66,99,99,99,99, 24,26,56,99,99,99,99,99, 47,66,99,99,99,99,99,99,
                                           99,99,99,99,99,99,99,99, 99,99,99,99,99,99,99,99, 99,99,99,99,99,99,99,99, 99,99,99,99,99,99,99,99]

    /// Tables in zig-zag order for a Photoshop 0–12 quality.
    static func tables(for q: Int) -> ([UInt8], [UInt8]) {
        if let t = photoshop[q] { return t }
        let ijg = 30 + Int(Double(max(0, min(12, q))) / 12.0 * 68.0)       // rough 0–12 → 30–98
        let scale = ijg < 50 ? 5000 / ijg : 200 - ijg * 2
        func make(_ base: [Int]) -> [UInt8] {
            var zz = [UInt8](repeating: 1, count: 64)
            for k in 0..<64 {
                let v = (base[JPEGEncoder.zigzag[k]] * scale + 50) / 100
                zz[k] = UInt8(max(1, min(255, v)))
            }
            return zz
        }
        return (make(stdLuma), make(stdChroma))
    }
}

enum JPEGEncoder {
    static let zigzag: [Int] = [0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,
                                35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63]

    // Annex K standard Huffman tables
    static let dcLumBits: [UInt8] = [0,1,5,1,1,1,1,1,1,0,0,0,0,0,0,0]
    static let dcLumVals: [UInt8] = [0,1,2,3,4,5,6,7,8,9,10,11]
    static let dcChrBits: [UInt8] = [0,3,1,1,1,1,1,1,1,1,1,0,0,0,0,0]
    static let dcChrVals: [UInt8] = [0,1,2,3,4,5,6,7,8,9,10,11]
    static let acLumBits: [UInt8] = [0,2,1,3,3,2,4,3,5,5,4,4,0,0,1,0x7d]
    static let acLumVals: [UInt8] = [
        0x01,0x02,0x03,0x00,0x04,0x11,0x05,0x12,0x21,0x31,0x41,0x06,0x13,0x51,0x61,0x07,
        0x22,0x71,0x14,0x32,0x81,0x91,0xa1,0x08,0x23,0x42,0xb1,0xc1,0x15,0x52,0xd1,0xf0,
        0x24,0x33,0x62,0x72,0x82,0x09,0x0a,0x16,0x17,0x18,0x19,0x1a,0x25,0x26,0x27,0x28,
        0x29,0x2a,0x34,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,0x49,
        0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,0x69,
        0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x83,0x84,0x85,0x86,0x87,0x88,0x89,
        0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,0xa5,0xa6,0xa7,
        0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,0xc2,0xc3,0xc4,0xc5,
        0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,0xe1,0xe2,
        0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,
        0xf9,0xfa]
    static let acChrBits: [UInt8] = [0,2,1,2,4,4,3,4,7,5,4,4,0,1,2,0x77]
    static let acChrVals: [UInt8] = [
        0x00,0x01,0x02,0x03,0x11,0x04,0x05,0x21,0x31,0x06,0x12,0x41,0x51,0x07,0x61,0x71,
        0x13,0x22,0x32,0x81,0x08,0x14,0x42,0x91,0xa1,0xb1,0xc1,0x09,0x23,0x33,0x52,0xf0,
        0x15,0x62,0x72,0xd1,0x0a,0x16,0x24,0x34,0xe1,0x25,0xf1,0x17,0x18,0x19,0x1a,0x26,
        0x27,0x28,0x29,0x2a,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,
        0x49,0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,
        0x69,0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x82,0x83,0x84,0x85,0x86,0x87,
        0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,0xa5,
        0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,0xc2,0xc3,
        0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,
        0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,
        0xf9,0xfa]

    struct HuffTable { var code = [UInt32](repeating: 0, count: 256); var size = [UInt8](repeating: 0, count: 256) }

    static func build(_ bits: [UInt8], _ vals: [UInt8]) -> HuffTable {
        var t = HuffTable(); var code: UInt32 = 0; var k = 0
        for len in 1...16 {
            for _ in 0..<Int(bits[len - 1]) {
                t.code[Int(vals[k])] = code; t.size[Int(vals[k])] = UInt8(len); code += 1; k += 1
            }
            code <<= 1
        }
        return t
    }

    // cos table: c[u*8+x] = C(u)/2 · cos((2x+1)uπ/16)
    static let cosTable: [Float] = {
        var t = [Float](repeating: 0, count: 64)
        for u in 0..<8 {
            let cu = u == 0 ? 1.0 / 2.0.squareRoot() : 1.0
            for x in 0..<8 { t[u * 8 + x] = Float(cu / 2 * cos(Double(2 * x + 1) * Double(u) * Double.pi / 16)) }
        }
        return t
    }()

    /// 8×8 forward DCT of level-shifted samples, quantised and returned in zig-zag order.
    @inline(__always)
    static func fdctQuantise(_ blk: UnsafeMutablePointer<Float>, _ qNatural: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Int32>) {
        let tmp = blk + 64          // caller provides 128 floats: block, then scratch
        let c = cosTable
        for y in 0..<8 {               // rows
            for u in 0..<8 {
                var s: Float = 0
                for x in 0..<8 { s += c[u * 8 + x] * blk[y * 8 + x] }
                tmp[y * 8 + u] = s
            }
        }
        for u in 0..<8 {               // columns
            for v in 0..<8 {
                var s: Float = 0
                for y in 0..<8 { s += c[v * 8 + y] * tmp[y * 8 + u] }
                blk[v * 8 + u] = s
            }
        }
        for k in 0..<64 {
            let n = zigzag[k]
            out[k] = Int32((blk[n] / qNatural[n]).rounded(.toNearestOrAwayFromZero))
        }
    }

    struct BitWriter {
        var data = Data()
        var acc: UInt32 = 0
        var n: Int = 0
        mutating func put(_ code: UInt32, _ size: Int) {
            acc = (acc << UInt32(size)) | (code & ((1 << UInt32(size)) - 1))
            n += size
            while n >= 8 {
                let b = UInt8((acc >> UInt32(n - 8)) & 0xFF)
                data.append(b); if b == 0xFF { data.append(0) }
                n -= 8
            }
            acc &= (n == 0) ? 0 : ((1 << UInt32(n)) - 1)
        }
        mutating func flush() { if n > 0 { put(0x7F, 7 - ((n - 1) % 8)) } }
    }

    @inline(__always)
    static func category(_ v: Int32) -> (Int, UInt32) {
        var a = v < 0 ? -v : v
        var nb = 0
        while a > 0 { nb += 1; a >>= 1 }
        let bits = v < 0 ? UInt32(bitPattern: Int32(v - 1)) : UInt32(v)
        return (nb, bits)
    }

    static func encodeBlock(_ coef: UnsafePointer<Int32>, _ prevDC: inout Int32, _ dc: HuffTable, _ ac: HuffTable, _ w: inout BitWriter) {
        let diff = coef[0] - prevDC; prevDC = coef[0]
        let (nb, bits) = category(diff)
        w.put(dc.code[nb], Int(dc.size[nb])); if nb > 0 { w.put(bits, nb) }
        var run = 0
        for k in 1..<64 {
            let v = coef[k]
            if v == 0 { run += 1; continue }
            while run > 15 { w.put(ac.code[0xF0], Int(ac.size[0xF0])); run -= 16 }
            let (s, b) = category(v)
            let sym = (run << 4) | s
            w.put(ac.code[sym], Int(ac.size[sym])); w.put(b, s)
            run = 0
        }
        if run > 0 { w.put(ac.code[0], Int(ac.size[0])) }
    }

    static func encode(_ img: RGBImage, quality: Int, iccProfile: Data?, dpi: Int = 72) -> Data {
        let (lzz, czz) = QuantTables.tables(for: quality)
        let sub = quality <= 6                      // 4:2:0
        var lq = [Float](repeating: 1, count: 64), cq = [Float](repeating: 1, count: 64)
        for k in 0..<64 { lq[zigzag[k]] = Float(lzz[k]); cq[zigzag[k]] = Float(czz[k]) }
        let W = img.width, H = img.height
        let mcu = sub ? 16 : 8
        let mcuX = (W + mcu - 1) / mcu, mcuY = (H + mcu - 1) / mcu
        let blocksPerMCU = sub ? 6 : 3

        var out = Data()
        func u16(_ v: Int) { out.append(UInt8((v >> 8) & 0xFF)); out.append(UInt8(v & 0xFF)) }
        func marker(_ m: UInt8) { out.append(0xFF); out.append(m) }
        marker(0xD8)
        // JFIF
        marker(0xE0); u16(16); out.append(contentsOf: Array("JFIF".utf8)); out.append(0)
        out.append(1); out.append(1); out.append(1); u16(dpi); u16(dpi); out.append(0); out.append(0)
        // ICC profile (chunked)
        if let icc = iccProfile, !icc.isEmpty {
            let chunk = 65519; let count = (icc.count + chunk - 1) / chunk
            for i in 0..<count {
                let part = icc.subdata(in: (i * chunk)..<min(icc.count, (i + 1) * chunk))
                marker(0xE2); u16(2 + 14 + part.count)
                out.append(contentsOf: Array("ICC_PROFILE".utf8)); out.append(0)
                out.append(UInt8(i + 1)); out.append(UInt8(count)); out.append(part)
            }
        }
        // DQT
        marker(0xDB); u16(2 + 65 * 2)
        out.append(0); out.append(contentsOf: lzz)
        out.append(1); out.append(contentsOf: czz)
        // SOF0
        marker(0xC0); u16(17); out.append(8); u16(H); u16(W); out.append(3)
        out.append(1); out.append(sub ? 0x22 : 0x11); out.append(0)
        out.append(2); out.append(0x11); out.append(1)
        out.append(3); out.append(0x11); out.append(1)
        // DHT
        let tables: [(UInt8, [UInt8], [UInt8])] = [(0x00, dcLumBits, dcLumVals), (0x10, acLumBits, acLumVals),
                                                   (0x01, dcChrBits, dcChrVals), (0x11, acChrBits, acChrVals)]
        var dhtLen = 2; for t in tables { dhtLen += 1 + 16 + t.2.count }
        marker(0xC4); u16(dhtLen)
        for t in tables { out.append(t.0); out.append(contentsOf: t.1); out.append(contentsOf: t.2) }
        // SOS
        marker(0xDA); u16(12); out.append(3)
        out.append(1); out.append(0x00); out.append(2); out.append(0x11); out.append(3); out.append(0x11)
        out.append(0); out.append(63); out.append(0)

        let dcL = build(dcLumBits, dcLumVals), acL = build(acLumBits, acLumVals)
        let dcC = build(dcChrBits, dcChrVals), acC = build(acChrBits, acChrVals)
        var w = BitWriter(); w.data.reserveCapacity(W * H)
        var pY: Int32 = 0, pCb: Int32 = 0, pCr: Int32 = 0

        let chunkRows = 16
        var coefs = [Int32](repeating: 0, count: chunkRows * mcuX * blocksPerMCU * 64)

        img.pixels.withUnsafeBufferPointer { px in
            var row0 = 0
            while row0 < mcuY {
                let rows = min(chunkRows, mcuY - row0)
                coefs.withUnsafeMutableBufferPointer { cb in
                    let cbase = cb.baseAddress!
                    lq.withUnsafeBufferPointer { lqp in
                        cq.withUnsafeBufferPointer { cqp in
                            DispatchQueue.concurrentPerform(iterations: rows * mcuX) { job in
                                let r = job / mcuX, mx = job % mcuX
                                let my = row0 + r
                                let dst = cbase + (r * mcuX + mx) * blocksPerMCU * 64
                                var Y = [Float](repeating: 0, count: mcu * mcu)
                                var Cb = [Float](repeating: 0, count: mcu * mcu)
                                var Cr = [Float](repeating: 0, count: mcu * mcu)
                                for yy in 0..<mcu {
                                    let sy = min(my * mcu + yy, H - 1)
                                    for xx in 0..<mcu {
                                        let sx = min(mx * mcu + xx, W - 1)
                                        let i = (sy * W + sx) * 3
                                        let R = Float(px[i]), G = Float(px[i + 1]), B = Float(px[i + 2])
                                        let o = yy * mcu + xx
                                        Y[o]  = (0.29900 * R + 0.58700 * G + 0.11400 * B).rounded()
                                        Cb[o] = (-0.16874 * R - 0.33126 * G + 0.50000 * B + 128).rounded()
                                        Cr[o] = (0.50000 * R - 0.41869 * G - 0.08131 * B + 128).rounded()
                                    }
                                }
                                var blk = [Float](repeating: 0, count: 128)
                                blk.withUnsafeMutableBufferPointer { b in
                                    let bp = b.baseAddress!
                                    var bi = 0
                                    let yBlocks = sub ? [(0, 0), (8, 0), (0, 8), (8, 8)] : [(0, 0)]
                                    for (ox, oy) in yBlocks {
                                        for y in 0..<8 { for x in 0..<8 { bp[y * 8 + x] = Y[(oy + y) * mcu + ox + x] - 128 } }
                                        fdctQuantise(bp, lqp.baseAddress!, dst + bi * 64); bi += 1
                                    }
                                    for plane in [Cb, Cr] {
                                        for y in 0..<8 {
                                            for x in 0..<8 {
                                                if sub {
                                                    let a = plane[(2 * y) * mcu + 2 * x] + plane[(2 * y) * mcu + 2 * x + 1]
                                                          + plane[(2 * y + 1) * mcu + 2 * x] + plane[(2 * y + 1) * mcu + 2 * x + 1]
                                                    bp[y * 8 + x] = (a / 4).rounded() - 128
                                                } else {
                                                    bp[y * 8 + x] = plane[y * mcu + x] - 128
                                                }
                                            }
                                        }
                                        fdctQuantise(bp, cqp.baseAddress!, dst + bi * 64); bi += 1
                                    }
                                }
                            }
                        }
                    }
                }
                coefs.withUnsafeBufferPointer { cb in
                    let base = cb.baseAddress!
                    for r in 0..<rows {
                        for mx in 0..<mcuX {
                            let p = base + (r * mcuX + mx) * blocksPerMCU * 64
                            let nY = sub ? 4 : 1
                            for b in 0..<nY { encodeBlock(p + b * 64, &pY, dcL, acL, &w) }
                            encodeBlock(p + nY * 64, &pCb, dcC, acC, &w)
                            encodeBlock(p + (nY + 1) * 64, &pCr, dcC, acC, &w)
                        }
                    }
                }
                row0 += rows
            }
        }
        w.flush()
        out.append(w.data)
        marker(0xD9)
        return out
    }
}
