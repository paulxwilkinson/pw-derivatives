import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct RecipeEditor: View {
    @EnvironmentObject var store: RecipeStore
    @State var selection: UUID?
    @State var draft: Recipe?
    @State var dirty = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(store.recipes) { r in Text(r.name).tag(r.id) }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button { addRecipe() } label: { Image(systemName: "plus") }.help("New recipe (copy of the selected one)")
                    Button { deleteRecipe() } label: { Image(systemName: "minus") }
                        .disabled(store.recipes.count < 2 || selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless).padding(8)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            if draft != nil {
                RecipeForm(recipe: Binding(get: { draft! }, set: { draft = $0; dirty = true }))
                    .toolbar {
                        ToolbarItemGroup {
                            if let p = store.problem { Text(p).foregroundStyle(.red).font(.caption) }
                            Button("Duplicate") { addRecipe() }
                                .help("Make a copy of this recipe to start a new one")
                                .disabled(dirty)
                            Button("Delete") { deleteRecipe() }
                                .help("Delete this recipe for everyone")
                                .disabled(store.recipes.count < 2 || selection == nil)
                            Button("Revert") { loadDraft() }.disabled(!dirty)
                            Button("Save") { save() }.keyboardShortcut("s").disabled(!dirty)
                        }
                    }
            } else {
                Text("Choose a recipe").foregroundStyle(.secondary)
            }
        }
        .onAppear {
            store.reloadIfChanged()
            if selection == nil { selection = store.recipes.first?.id }
            loadDraft()
        }
        .onChange(of: selection) { _ in loadDraft() }
    }

    func loadDraft() {
        draft = store.recipes.first { $0.id == selection }
        dirty = false
    }
    func save() {
        guard let d = draft, let i = store.recipes.firstIndex(where: { $0.id == d.id }) else { return }
        store.recipes[i] = d
        store.save()
        dirty = false
    }
    func addRecipe() {
        var r = store.recipes.first { $0.id == selection } ?? Recipe.pwDerivatives()
        r.id = UUID(); r.name = r.name + " copy"
        store.recipes.append(r); store.save()
        selection = r.id
    }
    func deleteRecipe() {
        guard let s = selection else { return }
        let a = NSAlert()
        a.messageText = "Delete this recipe for everyone?"
        a.informativeText = "Recipes are shared through Dropbox, so this removes it on every Mac."
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Delete")
        if a.runModal() == .alertSecondButtonReturn {
            store.recipes.removeAll { $0.id == s }; store.save()
            selection = store.recipes.first?.id
        }
    }
}

struct PredicateToggles: View {
    @Binding var when: [Predicate]
    var body: some View {
        HStack(spacing: 14) {
            Text("Only when:").foregroundStyle(.secondary)
            ForEach(Predicate.allCases) { p in
                Toggle(p.label, isOn: Binding(
                    get: { when.contains(p) },
                    set: { on in if on { if !when.contains(p) { when.append(p) } } else { when.removeAll { $0 == p } } }))
            }
        }
        .toggleStyle(.checkbox)
    }
}

struct RecipeForm: View {
    @Binding var recipe: Recipe

    var body: some View {
        Form {
            Section("Recipe") {
                TextField("Name", text: $recipe.name)
                Toggle("Delete source files from “\(recipe.tempFolderName)” folders after processing", isOn: $recipe.deleteTempSources)
                TextField("Temp folder name", text: $recipe.tempFolderName)
                Toggle("Upper-case .JPG extension", isOn: $recipe.extensionUppercase)
            }
            Section("Outputs") {
                Text("Folder tokens: \(Tokens.help)").font(.caption).foregroundStyle(.secondary)
                ForEach($recipe.outputs) { $o in
                    OutputEditor(output: $o, watermarks: recipe.watermarks) {
                        recipe.outputs.removeAll { $0.id == o.id }
                    }
                }
                Button("Add Output") {
                    recipe.outputs.append(OutputSpec(name: "New output", longEdge: 2000, quality: 10,
                                                     destinations: [Destination("{jobPath}/{job} - All JPGs/{job} - New")]))
                }
            }
            Section("Watermarks") {
                ForEach($recipe.watermarks) { $w in
                    WatermarkEditor(mark: $w,
                                    sizes: recipe.outputs.filter { $0.markIDs.contains(w.id) }.map { $0.longEdge ?? 2500 }) {
                        recipe.watermarks.removeAll { $0.id == w.id }
                    }
                }
                HStack {
                    Button("Add Image Watermark") {
                        recipe.watermarks.append(WatermarkSpec(name: "New watermark", file: "", scalePercent: 50, opacityPercent: 75,
                                                               offsetFromCentreX: 0, offsetFromBottom: 100))
                    }
                    Button("Add Text Watermark") { recipe.watermarks.append(WatermarkSpec.newText()) }
                        .help("Words and shooting data from {tokens}, e.g. {cameraModel} · {exposure} · {isoSpeedRating}")
                }
            }
            Section("File names") {
                ForEach($recipe.suffixes) { $s in
                    HStack {
                        TextField("Suffix", text: $s.suffix).frame(width: 90)
                        PredicateToggles(when: $s.when)
                        Spacer()
                        Button(role: .destructive) { recipe.suffixes.removeAll { $0.id == s.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Suffix Rule") { recipe.suffixes.append(SuffixRule(when: [], suffix: "_X")) }
                Text("The first rule that matches adds its suffix to every output's name.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Metadata") {
                TextField("Author", text: $recipe.metadata.author)
                TextField("Author's position", text: $recipe.metadata.authorPosition)
                TextField("Caption writer", text: $recipe.metadata.captionWriter)
                TextField("City", text: $recipe.metadata.city)
                TextField("County / state", text: $recipe.metadata.state)
                TextField("Country", text: $recipe.metadata.country)
                TextField("Website", text: $recipe.metadata.website)
                TextField("Copyright (year is added)", text: $recipe.metadata.copyrightPrefix)
                Toggle("Add keywords (job, tone, daylight, lightness, hex, orientation, season)", isOn: $recipe.metadata.addKeywords)
            }
        }
        .formStyle(.grouped)
    }
}

struct OutputEditor: View {
    @Binding var output: OutputSpec
    let watermarks: [WatermarkSpec]
    let remove: () -> Void
    @State var open = false

    var sizeText: String { output.longEdge.map { "\($0)px" } ?? "Full size" }
    var summary: String {
        var s = "· \(sizeText) · q\(output.quality)"
        let names = output.markIDs.compactMap { id in watermarks.first(where: { $0.id == id })?.name }
        if !names.isEmpty { s += " · " + names.joined(separator: " + ") }
        if !output.when.isEmpty { s += " · " + output.when.map { $0.label }.joined(separator: ", ") }
        return s
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name", text: $output.name)
                HStack {
                    Toggle("Full size", isOn: Binding(get: { output.longEdge == nil },
                                                      set: { output.longEdge = $0 ? nil : 2500 }))
                    if output.longEdge != nil {
                        TextField("Long edge", value: Binding(get: { output.longEdge ?? 2500 }, set: { output.longEdge = $0 }),
                                  format: .number).frame(width: 80)
                        Text("px")
                    }
                    Spacer()
                    Stepper("Quality \(output.quality)", value: $output.quality, in: 0...12)
                    if !QuantTables.hasExact(output.quality) {
                        Text("(approximate)").font(.caption).foregroundStyle(.orange)
                            .help("Photoshop's exact tables for this quality haven't been captured yet")
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Watermarks:").font(.callout)
                    if watermarks.isEmpty {
                        Text("None in this recipe yet").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(watermarks) { w in
                        Toggle(w.name + (w.isText ? " (text)" : ""), isOn: Binding(
                            get: { output.markIDs.contains(w.id) },
                            set: { on in
                                var ids = output.markIDs
                                if on { if !ids.contains(w.id) { ids.append(w.id) } } else { ids.removeAll { $0 == w.id } }
                                output.watermarkIDs = ids
                                output.watermarkID = nil
                            })).toggleStyle(.checkbox)
                    }
                }
                PredicateToggles(when: $output.when)
                Text("Save to (one folder per line):").font(.callout)
                ForEach($output.destinations) { $d in
                    HStack {
                        TextField("Folder", text: $d.template)
                        Toggle("Keep newest", isOn: Binding(get: { d.keepNewest != nil },
                                                            set: { d.keepNewest = $0 ? 1000 : nil })).toggleStyle(.checkbox)
                        if d.keepNewest != nil {
                            TextField("", value: Binding(get: { d.keepNewest ?? 1000 }, set: { d.keepNewest = $0 }),
                                      format: .number).frame(width: 60)
                        }
                        Button { output.destinations.removeAll { $0.id == d.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Add Folder") { output.destinations.append(Destination("{jobPath}/")) }
                    Spacer()
                    Button("Remove Output", role: .destructive, action: remove)
                }
            }
            .padding(.vertical, 4)
        } label: {
            HStack {
                Text(output.name).fontWeight(.medium)
                Text(summary).foregroundStyle(.secondary)
            }
        }
    }
}

struct WatermarkEditor: View {
    @Binding var mark: WatermarkSpec
    let sizes: [Int]
    let remove: () -> Void
    @State var open = false
    @State var placing = false
    @State var editingText = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
              if mark.isText {
                TextField("Name", text: $mark.name)
                Text((mark.text?.template ?? "").replacingOccurrences(of: "\n", with: "  ⏎  "))
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
                HStack {
                    Button("Edit Text Watermark…") { editingText = true }
                    Spacer()
                    Button("Remove Watermark", role: .destructive, action: remove)
                }
                .sheet(isPresented: $editingText) { TextMarkEditor(mark: $mark, sizes: sizes) }
              } else {
                TextField("Name", text: $mark.name)
                HStack {
                    TextField("File", text: $mark.file)
                    Button("Choose…") {
                        let p = NSOpenPanel(); p.allowedContentTypes = [.image]
                        if p.runModal() == .OK, let u = p.url {
                            let db = AppSettings.shared.dropboxRoot
                            mark.file = u.path.hasPrefix(db + "/") ? "{dropbox}" + u.path.dropFirst(db.count) : u.path
                        }
                    }
                }
                Picker("Placement", selection: Binding(
                    get: { mark.isGrid ? WatermarkMode.grid : WatermarkMode.classic },
                    set: { m in
                        if m == .grid { if mark.grid == nil { mark.grid = GridPlacement() }; mark.mode = .grid }
                        else { mark.mode = nil }
                    })) {
                    Text("Grid").tag(WatermarkMode.grid)
                    Text("Classic (matches the old script)").tag(WatermarkMode.classic)
                }
                .pickerStyle(.segmented)
                LabeledNumber("Opacity %", value: $mark.opacityPercent)
                if mark.isGrid {
                    GridFields(title: mark.gridPortrait == nil ? "All images" : "Landscape & square",
                               g: Binding(get: { mark.grid ?? GridPlacement() }, set: { mark.grid = $0 }))
                    Toggle("Different placement for portrait images", isOn: Binding(
                        get: { mark.gridPortrait != nil },
                        set: { mark.gridPortrait = $0 ? (mark.grid ?? GridPlacement()) : nil })).toggleStyle(.checkbox)
                    if mark.gridPortrait != nil {
                        GridFields(title: "Portrait",
                                   g: Binding(get: { mark.gridPortrait ?? GridPlacement() }, set: { mark.gridPortrait = $0 }))
                    }
                } else {
                    classicFields
                }
                HStack {
                    Button("Position Visually…") { placing = true }
                    Spacer()
                    Button("Remove Watermark", role: .destructive, action: remove)
                }
                .sheet(isPresented: $placing) { WatermarkPlacementView(mark: $mark, sizes: sizes) }
              }
            }
            .padding(.vertical, 4)
        } label: {
            Text(mark.name).fontWeight(.medium) + Text(summary).foregroundColor(.secondary)
        }
    }

    @ViewBuilder var classicFields: some View {
        LabeledNumber("Size %", value: $mark.scalePercent)
        HStack {
            LabeledNumber("Centre: px right of middle", value: $mark.offsetFromCentreX)
            LabeledNumber("Centre: px up from bottom", value: $mark.offsetFromBottom)
        }
        HStack {
            Toggle("Different height for tall images", isOn: Binding(
                get: { mark.offsetFromBottomTall != nil },
                set: { mark.offsetFromBottomTall = $0 ? mark.offsetFromBottom : nil })).toggleStyle(.checkbox)
            if mark.offsetFromBottomTall != nil {
                LabeledNumber("px up (tall)", value: Binding(get: { mark.offsetFromBottomTall ?? 0 },
                                                            set: { mark.offsetFromBottomTall = $0 }))
            }
        }
        Toggle("Shrink on very wide images (height ÷ width below 0.8)", isOn: Binding(
            get: { mark.veryWide != nil }, set: { mark.veryWide = $0 ? VeryWideRule() : nil })).toggleStyle(.checkbox)
        if mark.veryWide != nil {
            HStack {
                LabeledNumber("below ratio", value: Binding(get: { mark.veryWide!.belowRatio }, set: { mark.veryWide!.belowRatio = $0 }))
                LabeledNumber("size % = ratio ×", value: Binding(get: { mark.veryWide!.scaleFromRatio }, set: { mark.veryWide!.scaleFromRatio = $0 }))
                LabeledNumber("move up by", value: Binding(get: { -mark.veryWide!.offsetFromBottomAdjust },
                                                           set: { mark.veryWide!.offsetFromBottomAdjust = -$0 }))
            }
        }
        Text("Classic positions are pixels from the image centre, shared by every shape — the Grid is easier for new watermarks.")
            .font(.caption).foregroundStyle(.secondary)
    }

    var summary: String {
        if mark.isText {
            let g = mark.grid ?? GridPlacement()
            return "  Text · \(g.anchor.label) · \(String(format: "%.1f", g.sizePercent))% text size · \(Int(mark.opacityPercent))% opacity"
        }
        if mark.isGrid, let g = mark.grid {
            return "  \(g.anchor.label) · \(Int(g.sizePercent))% of short side · \(Int(mark.opacityPercent))% opacity"
        }
        return "  Classic · \(Int(mark.scalePercent))% · \(Int(mark.opacityPercent))% opacity"
    }
}

struct GridFields: View {
    let title: String
    @Binding var g: GridPlacement
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(title).frame(width: 130, alignment: .leading).foregroundStyle(.secondary)
            Picker("", selection: $g.anchor) {
                ForEach(Anchor.allCases) { a in Text(a.label).tag(a) }
            }
            .frame(width: 150)
            LabeledNumber("Size % of short side", value: $g.sizePercent)
            LabeledNumber("From side %", value: $g.marginX).disabled(g.anchor.column == 1)
            LabeledNumber("From top/bottom %", value: $g.marginY).disabled(g.anchor.row == 1)
        }
    }
}

struct LabeledNumber: View {
    let label: String
    @Binding var value: Double
    init(_ label: String, value: Binding<Double>) { self.label = label; self._value = value }
    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            TextField("", value: $value, format: .number).frame(width: 70)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: RecipeStore
    @EnvironmentObject var hot: HotFolder

    var body: some View {
        Form {
            Section("This Mac") {
                PathRow(label: "Dropbox folder", path: $settings.dropboxRoot, directory: true)
                PathRow(label: "Shared recipes file", path: $settings.recipesFile, directory: false)
                Stepper("Process \(settings.concurrency) file\(settings.concurrency == 1 ? "" : "s") at once",
                        value: $settings.concurrency, in: 1...6)
            }
            Section("Source folders") {
                FolderList(label: "Brand folders", paths: $settings.brandFolders)
                Text("Files beneath a Brand folder get the Brand (Keepers) outputs. The second folder down is the {category} and the third is the sub-type ({job}), e.g. Brand › 1. PW Keepers › Portraits › Sub-type.")
                    .font(.caption).foregroundStyle(.secondary)
                FolderList(label: "Job folders", paths: $settings.jobFolders)
                Text("Files beneath a Job folder get the Job outputs. The first folder down is the {category} and the second is the {job}, e.g. Active Jobs › 03 Portraits › 261003 Smith.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Files outside all of these folders are routed by the original script's path rules.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Hot folder") {
                Toggle("Watch for new files", isOn: $settings.hotFolderEnabled)
                PathRow(label: "Watch everything under", path: $settings.hotFolderRoot, directory: true)
                Picker("Recipe", selection: $settings.hotFolderRecipe) {
                    ForEach(store.recipes) { r in Text(r.name).tag(r.name) }
                }
                Text("Files arriving in any “\(store.recipe(named: settings.hotFolderRecipe)?.tempFolderName ?? "TIFFs_Temp")” folder beneath it are processed, with outputs routed to that file's own job.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack { Text(hot.status).foregroundStyle(.secondary); Spacer(); Button("Apply") { hot.restart() } }
            }
            Section {
                HStack {
                    Button("Reload Recipes") { store.load(); hot.restart() }
                    Button("Show Log") { NSWorkspace.shared.open(Log.url) }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

struct FolderList: View {
    let label: String
    @Binding var paths: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                Button("Add Folder…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
                    if p.runModal() == .OK {
                        for u in p.urls where !paths.contains(u.path) { paths.append(u.path) }
                    }
                }
            }
            if paths.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(Array(paths.enumerated()), id: \.offset) { i, path in
                HStack {
                    TextField("", text: Binding(get: { i < paths.count ? paths[i] : "" },
                                                set: { if i < paths.count { paths[i] = $0 } }))
                        .labelsHidden()
                    if !FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath) {
                        Text("not found").font(.caption).foregroundStyle(.orange)
                            .help("This folder isn't there right now (a drive may not be connected). It's kept and used when it is.")
                    }
                    Button { if i < paths.count { paths.remove(at: i) } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove")
                }
            }
        }
    }
}

struct PathRow: View {
    let label: String
    @Binding var path: String
    let directory: Bool
    var body: some View {
        HStack {
            TextField(label, text: $path)
            Button("Choose…") {
                let p = NSOpenPanel()
                p.canChooseDirectories = directory; p.canChooseFiles = !directory
                if p.runModal() == .OK, let u = p.url { path = u.path }
            }
        }
    }
}
