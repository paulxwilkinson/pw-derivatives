import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Editor for a text watermark: wording built from {tokens} (same names as the Copy EXIF plugin),
// with its own position, size and (optionally) wording for landscape, portrait and panoramic images.
// The three previews are drawn by the same code that makes the derivatives.

struct TextMarkEditor: View {
    @Binding var mark: WatermarkSpec
    let sizes: [Int]
    @Environment(\.dismiss) var dismiss

    @State var shape: ImageShape = .landscape
    @State var sample: RGBImage? = nil
    @State var sampleValues: [String: String]? = nil
    @State var sampleName = ""
    @State var backdrops: [ImageShape: RGBImage] = [:]
    @State var dragStart: GridPlacement? = nil

    static let previewLong = 1500
    static let families: [String] = NSFontManager.shared.availableFontFamilies

    var values: [String: String] { sampleValues ?? MetaTokens.demo }

    var style: Binding<TextMarkStyle> {
        Binding(get: { mark.text ?? TextMarkStyle() }, set: { mark.text = $0 })
    }

    func dims(_ s: ImageShape) -> (Int, Int) {
        let n = Self.previewLong
        switch s {
        case .landscape: return (n, n * 2 / 3)
        case .portrait: return (n * 2 / 3, n)
        case .pano: return (n, max(1, Int(Double(n) / max(3.0, mark.effectivePanoRatio * 1.05))))
        }
    }

    // MARK: per-shape bindings

    var ownGrid: Bool {
        switch shape {
        case .landscape: return true
        case .portrait: return mark.gridPortrait != nil
        case .pano: return mark.gridPano != nil
        }
    }

    var gridBinding: Binding<GridPlacement> {
        Binding(get: { mark.gridFor(shape, tall: shape == .portrait) },
                set: { g in
                    switch shape {
                    case .landscape: mark.grid = g
                    case .portrait: if mark.gridPortrait != nil { mark.gridPortrait = g } else { mark.grid = g }
                    case .pano: if mark.gridPano != nil { mark.gridPano = g } else { mark.grid = g }
                    }
                })
    }

    var ownGridToggle: Binding<Bool> {
        Binding(get: { shape == .portrait ? mark.gridPortrait != nil : mark.gridPano != nil },
                set: { on in
                    let base = mark.grid ?? GridPlacement()
                    if shape == .portrait { mark.gridPortrait = on ? base : nil } else { mark.gridPano = on ? base : nil }
                })
    }

    var templateEditable: Bool {
        switch shape {
        case .landscape: return true
        case .portrait: return mark.text?.templatePortrait != nil
        case .pano: return mark.text?.templatePano != nil
        }
    }

    var templateBinding: Binding<String> {
        Binding(get: { (mark.text ?? TextMarkStyle()).template(for: shape, tall: shape == .portrait) },
                set: { t in
                    var st = mark.text ?? TextMarkStyle()
                    switch shape {
                    case .landscape: st.template = t
                    case .portrait: if st.templatePortrait != nil { st.templatePortrait = t }
                    case .pano: if st.templatePano != nil { st.templatePano = t }
                    }
                    mark.text = st
                })
    }

    var ownTemplateToggle: Binding<Bool> {
        Binding(get: { shape == .portrait ? mark.text?.templatePortrait != nil : mark.text?.templatePano != nil },
                set: { on in
                    var st = mark.text ?? TextMarkStyle()
                    if shape == .portrait { st.templatePortrait = on ? st.template : nil }
                    else { st.templatePano = on ? st.template : nil }
                    mark.text = st
                })
    }

    func insert(_ s: String) {
        let b = templateBinding
        b.wrappedValue += s
    }

    func colourBinding(_ hex: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(nsColor: TextMark.colour(hex.wrappedValue)) },
                set: { c in hex.wrappedValue = TextMark.hex(NSColor(c)) })
    }

    // MARK: previews

    func rebuild() {
        var d: [ImageShape: RGBImage] = [:]
        for s in ImageShape.allCases {
            let (w, h) = dims(s)
            d[s] = sample.map { Imaging.fit($0, width: w, height: h) } ?? Imaging.sampleBackdrop(width: w, height: h)
        }
        backdrops = d
    }

    func chooseSample() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let u = p.url else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let img = try? Imaging.loadFlattened(u).0 else { return }
            let info = Meta.read(u)
            let vals = MetaTokens.values(url: u, info: info, ctx: nil, width: img.width, height: img.height,
                                         outputName: u.deletingPathExtension().lastPathComponent,
                                         recipe: RecipeStore.shared.recipes.first)
            var small = img
            if max(img.width, img.height) > 3000 {
                let (w, h) = Resample.size(forLongEdge: 3000, width: img.width, height: img.height)
                small = Resample.resize(img, toWidth: w, toHeight: h)
            }
            DispatchQueue.main.async {
                sample = small
                sampleValues = vals
                sampleName = u.lastPathComponent
                rebuild()
            }
        }
    }

    func drag(_ t: CGSize, k: CGFloat, W: Int, H: Int) {
        let gb = gridBinding
        if dragStart == nil { dragStart = gb.wrappedValue }
        guard var g = dragStart else { return }
        let short = Double(min(W, H))
        let dx = Double(t.width / k) / short * 100, dy = Double(t.height / k) / short * 100
        if g.anchor.column == 0 { g.marginX += dx } else if g.anchor.column == 2 { g.marginX -= dx }
        if g.anchor.row == 0 { g.marginY += dy } else if g.anchor.row == 2 { g.marginY -= dy }
        g.marginX = max(0, (g.marginX * 10).rounded() / 10)
        g.marginY = max(0, (g.marginY * 10).rounded() / 10)
        gb.wrappedValue = g
    }

    @ViewBuilder func preview(_ s: ImageShape) -> some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                if let b = backdrops[s],
                   let cg = Imaging.cgImage(Watermarker.applyText(mark, values: values, to: b,
                                                                   fullWidth: b.width, fullHeight: b.height)) {
                    let W = b.width
                    let H = b.height
                    let k = min(geo.size.width / CGFloat(W), geo.size.height / CGFloat(H))
                    Image(nsImage: NSImage(cgImage: cg, size: NSSize(width: W, height: H)))
                        .resizable().interpolation(.high)
                        .frame(width: CGFloat(W) * k, height: CGFloat(H) * k)
                        .overlay(Rectangle().stroke(s == shape ? Color.accentColor : Color.secondary.opacity(0.3),
                                                    lineWidth: s == shape ? 2 : 1))
                        .contentShape(Rectangle())
                        .onTapGesture { shape = s }
                        .gesture(DragGesture(minimumDistance: 2)
                            .onChanged { g in
                                if shape != s { shape = s }
                                drag(g.translation, k: k, W: W, H: H)
                            }
                            .onEnded { _ in dragStart = nil })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Text(s.label + (s == shape ? " — editing" : " — click to edit"))
                .font(.caption).foregroundStyle(s == shape ? Color.primary : Color.secondary)
        }
    }

    // MARK: controls

    func sliderRow(_ t: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String) -> some View {
        HStack {
            Text(t).frame(width: 120, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = ($0 * 10).rounded() / 10 }), in: range)
            Text(String(format: "%.1f", value.wrappedValue) + unit).monospacedDigit().frame(width: 130, alignment: .leading)
        }
    }

    var tokenBar: some View {
        HStack(spacing: 6) {
            Text("Insert:").font(.caption).foregroundStyle(.secondary)
            ForEach(MetaTokens.groups) { group in
                Menu(group.name) {
                    ForEach(group.tokens) { tok in
                        Button("\(tok.label)   {\(tok.key)}") { insert("{\(tok.key)}") }
                    }
                }
                .fixedSize()
            }
            Button("New Line") { insert("\n") }
        }
        .disabled(!templateEditable)
    }

    var shapeColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $shape) {
                ForEach(ImageShape.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            if shape != .landscape {
                Toggle("Own position and size for \(shape.label.lowercased()) images", isOn: ownGridToggle)
                    .toggleStyle(.checkbox)
                Toggle("Own wording for \(shape.label.lowercased()) images", isOn: ownTemplateToggle)
                    .toggleStyle(.checkbox)
            }
            Text(templateEditable ? "Wording" : "Wording (same as landscape)").font(.callout).bold()
            TextEditor(text: templateBinding)
                .font(.system(.body, design: .monospaced))
                .frame(height: 72)
                .disabled(!templateEditable)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            tokenBar
            HStack(alignment: .top, spacing: 16) {
                AnchorGrid(anchor: gridBinding.anchor)
                VStack(alignment: .leading, spacing: 6) {
                    sliderRow("Text size", gridBinding.sizePercent, 0.5...8, "% of short side")
                    sliderRow("From side", gridBinding.marginX, 0...30, "%")
                        .disabled(gridBinding.wrappedValue.anchor.column == 1)
                    sliderRow("From top/bottom", gridBinding.marginY, 0...30, "%")
                        .disabled(gridBinding.wrappedValue.anchor.row == 1)
                }
            }
            if !ownGrid {
                Text("Using the landscape position: changes here move it for landscapes too. Tick “Own position” to set this shape separately.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var styleColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Style (all shapes)").font(.callout).bold()
            HStack {
                Picker("Font", selection: style.fontFamily) {
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Bold", isOn: style.bold).toggleStyle(.checkbox)
            }
            HStack {
                ColorPicker("Colour", selection: colourBinding(style.colourHex), supportsOpacity: false)
                Spacer()
                Picker("", selection: style.align) {
                    ForEach(TextAlign.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
            }
            sliderRow("Opacity", $mark.opacityPercent, 5...100, "%")
            sliderRow("Line spacing", style.lineSpacing, 0.8...2.0, "×")
            Toggle("Soft shadow", isOn: style.shadow).toggleStyle(.checkbox)
            Toggle("Background box", isOn: style.box).toggleStyle(.checkbox)
            if style.wrappedValue.box {
                ColorPicker("Box colour", selection: colourBinding(style.boxColourHex), supportsOpacity: false)
                sliderRow("Box opacity", style.boxOpacity, 0...100, "%")
                sliderRow("Box padding", style.boxPadding, 0...2, "× text")
            }
            HStack {
                Text("Missing data shows as")
                TextField("", text: style.missing).frame(width: 70)
            }
            Toggle("Leave out lines with no data at all", isOn: style.dropEmptyLines).toggleStyle(.checkbox)
            sliderRow("Panoramic from", Binding(get: { mark.effectivePanoRatio },
                                                set: { mark.panoRatio = $0 }), 1.6...4, " : 1")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Name", text: $mark.name).font(.headline).frame(maxWidth: 280)
                Spacer()
                Text(sampleName.isEmpty ? "Showing example data" : "Data from \(sampleName)")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Sample Image…") { chooseSample() }
            }
            HStack(alignment: .top, spacing: 12) {
                preview(.landscape)
                preview(.portrait).frame(maxWidth: 240)
            }
            .frame(height: 300)
            preview(.pano).frame(height: 150)
            Divider()
            HStack(alignment: .top, spacing: 24) {
                shapeColumn.frame(minWidth: 460)
                styleColumn.frame(width: 360)
            }
            HStack {
                Text("Text size and distances are a percentage of the image's short side, so the mark looks the same at every output size.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 1040, minHeight: 900)
        .onAppear {
            if mark.text == nil { mark.text = TextMarkStyle() }
            if mark.grid == nil { mark.grid = GridPlacement(anchor: .bottomLeft, marginX: 3, marginY: 3, sizePercent: 2.2) }
            rebuild()
        }
        .onChange(of: mark.panoRatio) { _ in rebuild() }
    }
}
