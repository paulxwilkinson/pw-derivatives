import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Visual watermark placement: renders the real watermark with the same code the
// derivatives use, on a sample image at a real output size, and lets you drag it.

extension Imaging {
    static func cgImage(_ img: RGBImage) -> CGImage? {
        guard let prov = CGDataProvider(data: Data(img.pixels) as CFData) else { return nil }
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 24,
                       bytesPerRow: img.width * 3, space: srgbSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Centre crop to an aspect ratio, then resize to the given size.
    static func fit(_ img: RGBImage, width w: Int, height h: Int) -> RGBImage {
        let target = Double(w) / Double(h), src = Double(img.width) / Double(img.height)
        var cw = img.width, ch = img.height
        if src > target { cw = Int(Double(img.height) * target) } else { ch = Int(Double(img.width) / target) }
        let x0 = (img.width - cw) / 2, y0 = (img.height - ch) / 2
        var px = [UInt8](repeating: 0, count: cw * ch * 3)
        for y in 0..<ch {
            let s = ((y + y0) * img.width + x0) * 3, d = y * cw * 3
            for k in 0..<(cw * 3) { px[d + k] = img.pixels[s + k] }
        }
        return Resample.resize(RGBImage(width: cw, height: ch, pixels: px), toWidth: w, toHeight: h)
    }

    static func sampleBackdrop(width w: Int, height h: Int) -> RGBImage {
        var px = [UInt8](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                let t = Double(y) / Double(h), u = Double(x) / Double(w)
                let v = 35 + 70 * (1 - t) + 18 * sin(u * 9) * (1 - t)
                let i = (y * w + x) * 3
                px[i] = UInt8(max(0, min(255, v + 6))); px[i + 1] = UInt8(max(0, min(255, v))); px[i + 2] = UInt8(max(0, min(255, v - 4)))
            }
        }
        return RGBImage(width: w, height: h, pixels: px)
    }
}

struct AnchorGrid: View {
    @Binding var anchor: Anchor
    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { c in
                        let a = Anchor.at(row: r, column: c)
                        Button { anchor = a } label: {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(anchor == a ? Color.accentColor : Color.secondary.opacity(0.25))
                                .frame(width: 30, height: 20)
                        }
                        .buttonStyle(.plain)
                        .help(a.label)
                    }
                }
            }
        }
    }
}

struct GridSliders: View {
    @Binding var g: GridPlacement
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Size", value: $g.sizePercent, range: 5...100, unit: "% of short side")
            row("From side", value: $g.marginX, range: 0...30, unit: "%").disabled(g.anchor.column == 1)
            row("From top/bottom", value: $g.marginY, range: 0...30, unit: "%").disabled(g.anchor.row == 1)
        }
    }
    func row(_ t: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        HStack {
            Text(t).frame(width: 110, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 * 10).rounded() / 10 }), in: range)
            Text(String(format: "%.1f", value.wrappedValue) + unit).monospacedDigit().frame(width: 130, alignment: .leading)
        }
    }
}

struct WatermarkPlacementView: View {
    @Binding var mark: WatermarkSpec
    let sizes: [Int]
    @Environment(\.dismiss) var dismiss

    @State var longEdge: Int
    @State var sample: RGBImage? = nil
    @State var landscape: RGBImage? = nil
    @State var portrait: RGBImage? = nil
    @State var markImage: RGBAFloatImage? = nil
    @State var markPath = ""
    @State var problem: String? = nil
    @State var dragStart: WatermarkSpec? = nil

    init(mark: Binding<WatermarkSpec>, sizes: [Int]) {
        _mark = mark
        let s = sizes.isEmpty ? [1800] : Array(Set(sizes)).sorted(by: >)
        self.sizes = s
        _longEdge = State(initialValue: s.last ?? 1800)
    }

    // MARK: data

    func loadMark() {
        let path = Tokens.expand(mark.file, ctx: nil, dropbox: AppSettings.shared.dropboxRoot)
        guard path != markPath || markImage == nil else { return }
        markPath = path
        do { markImage = try Imaging.loadWatermark(URL(fileURLWithPath: path)); problem = nil }
        catch { markImage = nil; problem = "Can't load the watermark file: \(error.localizedDescription)" }
    }

    func rebuild() {
        let n = longEdge, s = Int((Double(n) * 2 / 3).rounded())
        landscape = sample.map { Imaging.fit($0, width: n, height: s) } ?? Imaging.sampleBackdrop(width: n, height: s)
        portrait = sample.map { Imaging.fit($0, width: s, height: n) } ?? Imaging.sampleBackdrop(width: s, height: n)
    }

    func chooseSample() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]
        if p.runModal() == .OK, let u = p.url {
            DispatchQueue.global(qos: .userInitiated).async {
                let img = try? Imaging.loadFlattened(u).0
                let small = img.map { i -> RGBImage in
                    guard max(i.width, i.height) > 3000 else { return i }
                    let (w, h) = Resample.size(forLongEdge: 3000, width: i.width, height: i.height)
                    return Resample.resize(i, toWidth: w, toHeight: h)
                }
                DispatchQueue.main.async { sample = small; rebuild() }
            }
        }
    }

    func frame(on b: RGBImage) -> (x: Int, y: Int, w: Int, h: Int)? {
        guard let m = markImage else { return nil }
        return Watermarker.frame(markWidth: m.width, markHeight: m.height, spec: mark,
                                 width: b.width, height: b.height, fullWidth: b.width, fullHeight: b.height)
    }

    func render(_ b: RGBImage) -> NSImage? {
        let out = markImage.map { Watermarker.apply($0, spec: mark, to: b, fullWidth: b.width, fullHeight: b.height) } ?? b
        guard let cg = Imaging.cgImage(out) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.width, height: out.height))
    }

    // Converts the current classic placement (as seen on a landscape) into a grid placement.
    func convertToGrid() {
        var g = GridPlacement()
        let W = 1800, H = 1200
        if let m = markImage {
            let f = Watermarker.frame(markWidth: m.width, markHeight: m.height, spec: mark, width: W, height: H, fullWidth: W, fullHeight: H)
            let short = Double(H)
            let cx = Double(f.x) + Double(f.w) / 2, cy = Double(f.y) + Double(f.h) / 2
            let col = cx < Double(W) / 3 ? 0 : (cx > Double(W) * 2 / 3 ? 2 : 1)
            let row = cy < Double(H) / 3 ? 0 : (cy > Double(H) * 2 / 3 ? 2 : 1)
            g.anchor = Anchor.at(row: row, column: col)
            func r1(_ v: Double) -> Double { max(0, (v * 10).rounded() / 10) }
            g.sizePercent = r1(Double(f.w) / short * 100)
            g.marginX = col == 0 ? r1(Double(f.x) / short * 100) : (col == 2 ? r1(Double(W - f.x - f.w) / short * 100) : 4)
            g.marginY = row == 0 ? r1(Double(f.y) / short * 100) : (row == 2 ? r1(Double(H - f.y - f.h) / short * 100) : 4)
        }
        mark.grid = g
        mark.mode = .grid
    }

    func drag(_ t: CGSize, k: CGFloat, W: Int, H: Int, isPortrait: Bool) {
        if dragStart == nil { dragStart = mark }
        guard let s = dragStart else { return }
        let dx = Double(t.width / k), dy = Double(t.height / k)
        if s.isGrid {
            let usePortrait = isPortrait && s.gridPortrait != nil
            var g = usePortrait ? s.gridPortrait! : (s.grid ?? GridPlacement())
            let short = Double(min(W, H))
            let ddx = dx / short * 100, ddy = dy / short * 100
            if g.anchor.column == 0 { g.marginX += ddx } else if g.anchor.column == 2 { g.marginX -= ddx }
            if g.anchor.row == 0 { g.marginY += ddy } else if g.anchor.row == 2 { g.marginY -= ddy }
            g.marginX = max(0, (g.marginX * 10).rounded() / 10)
            g.marginY = max(0, (g.marginY * 10).rounded() / 10)
            if usePortrait { mark.gridPortrait = g } else { mark.grid = g }
        } else {
            mark.offsetFromCentreX = (s.offsetFromCentreX + dx).rounded()
            let eff = Watermarker.placement(s, fullWidth: W, fullHeight: H).offsetFromBottom
            let v = (eff - dy).rounded()
            if isPortrait {
                if s.offsetFromBottomTall != nil { mark.offsetFromBottomTall = v } else { mark.offsetFromBottom = v }
            } else if let vw = s.veryWide, Double(H) / Double(W) < vw.belowRatio {
                mark.offsetFromBottom = v - vw.offsetFromBottomAdjust
            } else {
                mark.offsetFromBottom = v
            }
        }
    }

    // MARK: views

    @ViewBuilder func preview(_ img: RGBImage?, title: String, isPortrait: Bool) -> some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                if let b = img, let ns = render(b) {
                    let W = b.width
                    let H = b.height
                    let k = min(geo.size.width / CGFloat(W), geo.size.height / CGFloat(H))
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: ns).resizable().interpolation(.high)
                            .frame(width: CGFloat(W) * k, height: CGFloat(H) * k)
                        if let f = frame(on: b) {
                            Rectangle().stroke(Color.accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                .frame(width: CGFloat(f.w) * k, height: CGFloat(f.h) * k)
                                .offset(x: CGFloat(f.x) * k, y: CGFloat(f.y) * k)
                        }
                    }
                    .frame(width: CGFloat(W) * k, height: CGFloat(H) * k)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { g in drag(g.translation, k: k, W: W, H: H, isPortrait: isPortrait) }
                        .onEnded { _ in dragStart = nil })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    var gridControls: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                Text(mark.gridPortrait == nil ? "All images" : "Landscape & square").font(.callout).bold()
                HStack(alignment: .top, spacing: 16) {
                    AnchorGrid(anchor: Binding(get: { (mark.grid ?? GridPlacement()).anchor },
                                               set: { var g = mark.grid ?? GridPlacement(); g.anchor = $0; mark.grid = g }))
                    GridSliders(g: Binding(get: { mark.grid ?? GridPlacement() }, set: { mark.grid = $0 }))
                }
            }
            if mark.gridPortrait != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Portrait").font(.callout).bold()
                    HStack(alignment: .top, spacing: 16) {
                        AnchorGrid(anchor: Binding(get: { (mark.gridPortrait ?? GridPlacement()).anchor },
                                                   set: { var g = mark.gridPortrait ?? GridPlacement(); g.anchor = $0; mark.gridPortrait = g }))
                        GridSliders(g: Binding(get: { mark.gridPortrait ?? GridPlacement() }, set: { mark.gridPortrait = $0 }))
                    }
                }
            }
        }
    }

    var classicControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Size").frame(width: 110, alignment: .leading)
                Slider(value: Binding(get: { mark.scalePercent }, set: { mark.scalePercent = $0.rounded() }), in: 5...200)
                Text("\(Int(mark.scalePercent))%").monospacedDigit().frame(width: 60, alignment: .leading)
            }
            if mark.veryWide != nil {
                HStack {
                    Text("Wide: ratio ×").frame(width: 110, alignment: .leading)
                    Slider(value: Binding(get: { mark.veryWide!.scaleFromRatio }, set: { mark.veryWide!.scaleFromRatio = $0.rounded() }), in: 20...300)
                    Text("\(Int(mark.veryWide!.scaleFromRatio))").monospacedDigit().frame(width: 60, alignment: .leading)
                }
            }
            HStack {
                Toggle("Separate height for portraits", isOn: Binding(
                    get: { mark.offsetFromBottomTall != nil },
                    set: { mark.offsetFromBottomTall = $0 ? mark.offsetFromBottom : nil })).toggleStyle(.checkbox)
                Toggle("Shrink on wide images", isOn: Binding(
                    get: { mark.veryWide != nil }, set: { mark.veryWide = $0 ? VeryWideRule() : nil })).toggleStyle(.checkbox)
                Spacer()
                Button("Centre Horizontally") { mark.offsetFromCentreX = 0 }
            }
            Text("Classic positions are measured in pixels from the image centre and shared by every shape, as the old script did. Switch to Grid for placements that adapt to portraits and landscapes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(mark.name).font(.headline)
                Picker("", selection: Binding(
                    get: { mark.isGrid ? WatermarkMode.grid : WatermarkMode.classic },
                    set: { m in
                        if m == .grid { if mark.grid == nil { convertToGrid() } else { mark.mode = .grid } }
                        else { mark.mode = nil }
                    })) {
                    Text("Grid").tag(WatermarkMode.grid)
                    Text("Classic").tag(WatermarkMode.classic)
                }
                .pickerStyle(.segmented).frame(width: 180)
                Spacer()
                if sizes.count > 1 {
                    Picker("Output", selection: $longEdge) { ForEach(sizes, id: \.self) { Text("\($0)px").tag($0) } }
                        .frame(width: 150)
                } else {
                    Text("\(longEdge)px output").foregroundStyle(.secondary)
                }
                Button("Sample Image…") { chooseSample() }
            }
            if let p = problem { Text(p).foregroundStyle(.red).font(.callout) }

            HStack(spacing: 16) {
                preview(landscape, title: "Landscape 3:2 · drag to move", isPortrait: false)
                preview(portrait, title: "Portrait 2:3 · drag to move", isPortrait: true)
                    .frame(maxWidth: 360)
            }
            .frame(minHeight: 380)

            if mark.isGrid {
                gridControls
                Toggle("Different placement for portrait images", isOn: Binding(
                    get: { mark.gridPortrait != nil },
                    set: { mark.gridPortrait = $0 ? (mark.grid ?? GridPlacement()) : nil })).toggleStyle(.checkbox)
            } else {
                classicControls
            }

            HStack {
                Text("Opacity").frame(width: 110, alignment: .leading)
                Slider(value: Binding(get: { mark.opacityPercent }, set: { mark.opacityPercent = $0.rounded() }), in: 5...100)
                    .frame(maxWidth: 300)
                Text("\(Int(mark.opacityPercent))%").monospacedDigit()
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 1000, minHeight: 720)
        .onAppear { loadMark(); rebuild() }
        .onChange(of: longEdge) { _ in rebuild() }
        .onChange(of: mark.file) { _ in loadMark() }
    }
}
