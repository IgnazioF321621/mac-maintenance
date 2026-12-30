import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Icone personalizzate per le cartelle: colore, simbolo, emoji o una propria immagine.
enum FolderIcons {
    enum Overlay: String, CaseIterable, Identifiable {
        case none = "Solo colore", symbol = "Simbolo", emoji = "Emoji", image = "Immagine"
        var id: String { rawValue }
    }

    struct Design {
        var color: NSColor = NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        var overlay: Overlay = .symbol
        var symbol = "doc.text.fill"
        var emoji = "🧾"
        var image: NSImage?
    }

    static let symbols = [
        "doc.text.fill", "eurosign.circle.fill", "creditcard.fill", "house.fill", "car.fill", "heart.fill",
        "cross.case.fill", "figure.run", "briefcase.fill", "building.2.fill", "graduationcap.fill", "book.fill",
        "airplane", "photo.fill", "film.fill", "music.note", "gamecontroller.fill", "laptopcomputer",
        "star.fill", "lightbulb.fill", "person.fill", "person.2.fill", "cart.fill", "gift.fill",
        "leaf.fill", "pawprint.fill", "hammer.fill", "wrench.and.screwdriver.fill", "chart.bar.fill", "tray.full.fill",
        "archivebox.fill", "lock.fill", "bolt.fill", "drop.fill", "flame.fill", "globe.europe.africa.fill",
    ]

    static let emojis = ["🧾", "💶", "🏠", "🚗", "❤️", "🩺", "💪", "💼", "🎓", "📚", "✈️", "📷", "🎬", "🎵", "💡", "⭐️", "👨‍👩‍👧", "🛒", "🎁", "🌱", "🐾", "🔧", "📊", "🔒"]

    static let palette: [NSColor] = [
        NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1), NSColor(calibratedRed: 0.90, green: 0.30, blue: 0.30, alpha: 1),
        NSColor(calibratedRed: 0.95, green: 0.65, blue: 0.20, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.82, blue: 0.25, alpha: 1),
        NSColor(calibratedRed: 0.35, green: 0.72, blue: 0.40, alpha: 1), NSColor(calibratedRed: 0.20, green: 0.62, blue: 0.62, alpha: 1),
        NSColor(calibratedRed: 0.30, green: 0.55, blue: 0.90, alpha: 1), NSColor(calibratedRed: 0.40, green: 0.36, blue: 0.82, alpha: 1),
        NSColor(calibratedRed: 0.70, green: 0.40, blue: 0.80, alpha: 1), NSColor(calibratedRed: 0.90, green: 0.45, blue: 0.65, alpha: 1),
        NSColor(calibratedRed: 0.55, green: 0.45, blue: 0.38, alpha: 1), NSColor(calibratedRed: 0.45, green: 0.48, blue: 0.52, alpha: 1),
    ]

    /// Disegna l'icona: cartella di macOS colorata, con sopra simbolo, emoji o immagine.
    static func render(_ d: Design, size: CGFloat = 512) -> NSImage {
        let base = NSWorkspace.shared.icon(for: .folder)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        base.draw(in: rect)
        // Colore: tinta che mantiene le ombre della cartella originale.
        d.color.withAlphaComponent(1).set()
        rect.fill(using: .color)
        d.color.withAlphaComponent(0.45).set()
        rect.fill(using: .multiply)
        // Il colore resta solo dove c'è la cartella.
        base.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)

        let body = NSRect(x: size * 0.22, y: size * 0.20, width: size * 0.56, height: size * 0.42)
        switch d.overlay {
        case .none:
            break
        case .symbol:
            let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.30, weight: .semibold)
                .applying(.init(paletteColors: [darker(d.color, by: 0.45)]))
            if let s = NSImage(systemSymbolName: d.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let r = fit(s.size, in: body.insetBy(dx: size * 0.04, dy: size * 0.02))
                s.draw(in: r, from: .zero, operation: .sourceOver, fraction: 0.9)
            }
        case .emoji:
            let font = NSFont.systemFont(ofSize: size * 0.30)
            let str = NSAttributedString(string: String(d.emoji.prefix(2)), attributes: [.font: font])
            let sz = str.size()
            str.draw(at: NSPoint(x: body.midX - sz.width / 2, y: body.midY - sz.height / 2))
        case .image:
            if let pic = d.image {
                let frame = body.insetBy(dx: size * 0.01, dy: size * 0.01)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: frame, xRadius: size * 0.03, yRadius: size * 0.03).addClip()
                pic.draw(in: fill(pic.size, in: frame), from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        return img
    }

    static func darker(_ c: NSColor, by f: CGFloat) -> NSColor {
        let rgb = c.usingColorSpace(.deviceRGB) ?? c
        return NSColor(deviceRed: rgb.redComponent * (1 - f), green: rgb.greenComponent * (1 - f), blue: rgb.blueComponent * (1 - f), alpha: 1)
    }

    static func fit(_ s: NSSize, in r: NSRect) -> NSRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = min(r.width / s.width, r.height / s.height)
        let w = s.width * k, h = s.height * k
        return NSRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    static func fill(_ s: NSSize, in r: NSRect) -> NSRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = max(r.width / s.width, r.height / s.height)
        let w = s.width * k, h = s.height * k
        return NSRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    // MARK: Sicurezza

    static func refusal(_ url: URL) -> String? {
        let p = url.standardizedFileURL.path
        let home = Safety.home.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { return "Non è una cartella" }
        if p == "/" || p == home { return "Cartella principale del Mac: non si tocca" }
        if let why = ExternalDisk.refusal(url) { return why }
        if ExternalDisk.isVolumeRoot(url) { return "È un disco intero: scegli una sua cartella" }
        if Safety.isProtected(url) { return "Cartella di sistema o di un'app: non si tocca" }
        if !p.hasPrefix(home + "/") && !p.hasPrefix("/Volumes/") { return "Fuori dalla tua cartella Inizio" }
        if p.hasPrefix(home + "/Library/") && !p.hasPrefix(Safety.iCloudDrive.path) { return "Libreria di macOS: non si tocca" }
        if p.hasPrefix(home + "/Applications") || p.hasSuffix(".app") { return "Cartella di app: non si tocca" }
        if (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { return "È un pacchetto, non una cartella" }
        return nil
    }

    // MARK: Elenco delle cartelle personalizzate

    struct Record: Codable, Hashable { let path: String; let date: Date }

    static var recordURL: URL {
        Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac/icone-cartelle.json")
    }

    static func loadRecords() -> [Record] {
        guard let data = try? Data(contentsOf: recordURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return ((try? dec.decode([Record].self, from: data)) ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func saveRecords(_ r: [Record]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(r).write(to: recordURL, options: .atomic)
    }

    /// Mette l'icona. nil = riuscito.
    static func apply(_ image: NSImage?, to url: URL) -> String? {
        if let r = refusal(url) { return r }
        return NSWorkspace.shared.setIcon(image, forFile: url.path, options: []) ? nil : "macOS non ha permesso di cambiare l'icona"
    }

    static func inICloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
            || url.path.hasPrefix(Safety.iCloudDrive.path)
    }
}

// MARK: - Vista

struct FolderIconsView: View {
    @EnvironmentObject var model: AppModel
    @State private var design = FolderIcons.Design()
    @State private var folders: [URL] = []
    @State private var records: [FolderIcons.Record] = FolderIcons.loadRecords()
    @State private var message: String?
    @State private var tick = 0
    /// Secondo passo: colore e simbolo.
    @State private var styling: Bool

    init(styling: Bool = false, folders: [URL] = []) {
        _styling = State(initialValue: styling)
        _folders = State(initialValue: folders)
    }

    private var suggestions: [URL] {
        let docs = OrgFolder.documents.url
        let items = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && FolderIcons.refusal($0) == nil }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(16).map { $0 }
    }

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                StepTrail(names: ["Cartelle", "Aspetto"], current: styling ? 1 : 0) { _ in Motion.run { styling = false } }
                if let message {
                    InfoBox(icon: "info.circle", text: message, tint: message.contains("Non") || message.contains("non ") ? .orange : .green)
                }
                if styling {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 20) {
                            previewPane
                            editor
                        }
                        HStack {
                            Spacer()
                            BigButton("Applica a \(Fmt.count(folders.count, "cartella", "cartelle"))") { applyAll() }.disabled(folders.isEmpty)
                            Button("Rimetti l'icona normale") { reset(folders); folders = []; Motion.run { styling = false } }.buttonStyle(.link)
                            Spacer()
                        }
                    }
                    .transition(.step)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        foldersPane
                        if !records.isEmpty { recordsPane }
                    }
                    .transition(.step)
                }
            }
            .padding(.top, 8)
        }
        .onAppear(perform: takeDrop)
        .onChange(of: model.pendingDrop) { _, _ in takeDrop() }
    }

    /// Cartelle trascinate → nell'elenco. Un'immagine trascinata → diventa l'icona.
    private func takeDrop() {
        guard let d = model.pendingDrop, d.item == .folderIcons else { return }
        model.pendingDrop = nil
        let (dirs, files) = FileDrop.split(d.urls)
        var refused: [String] = []
        for u in dirs {
            if let why = FolderIcons.refusal(u) { refused.append("\(u.lastPathComponent): \(why)") } else if !folders.contains(u) { folders.append(u) }
        }
        var usedImage = false
        if let img = files.lazy.compactMap({ u -> NSImage? in
            guard let t = UTType(filenameExtension: u.pathExtension), t.conforms(to: .image) else { return nil }
            return NSImage(contentsOf: u)
        }).first {
            update { design.overlay = .image; design.image = img }
            usedImage = true
            if !folders.isEmpty { styling = true }
        }
        if !files.isEmpty && !usedImage { refused.append("i file non sono cartelle né immagini") }
        message = refused.isEmpty ? nil : "Non posso usare: " + refused.joined(separator: "; ")
    }

    private var previewPane: some View {
        VStack(spacing: 8) {
            Image(nsImage: FolderIcons.render(design, size: 256))
                .resizable()
                .frame(width: 200, height: 200)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                .id(tick)
                .transition(Motion.reduced ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            Text(folders.isEmpty ? "Anteprima" : (folders.count == 1 ? folders[0].lastPathComponent : "\(folders.count) cartelle"))
                .font(.headline).lineLimit(1)
        }
        .frame(width: 220)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Colore").font(.headline)
            HStack(spacing: 8) {
                ForEach(Array(FolderIcons.palette.enumerated()), id: \.offset) { _, c in
                    Button { update { design.color = c } } label: {
                        Circle().fill(Color(nsColor: c)).frame(width: 24, height: 24)
                            .overlay(Circle().stroke(Color.primary.opacity(c == design.color ? 0.8 : 0), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.accessibilityName)
                    .accessibilityAddTraits(c == design.color ? .isSelected : [])
                }
                ColorPicker("", selection: Binding(get: { Color(nsColor: design.color) },
                                                   set: { c in update { design.color = NSColor(c) } }))
                    .labelsHidden()
            }
            Picker("Sopra la cartella", selection: Binding(get: { design.overlay }, set: { v in update { design.overlay = v } })) {
                ForEach(FolderIcons.Overlay.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 420)
            switch design.overlay {
            case .none:
                EmptyView()
            case .symbol:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 34, maximum: 34), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(FolderIcons.symbols, id: \.self) { s in
                        Image(systemName: s).font(.system(size: 16))
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 6).fill(s == design.symbol ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08)))
                            .onTapGesture { update { design.symbol = s } }
                    }
                }
            case .emoji:
                HStack {
                    TextField("Emoji", text: Binding(get: { design.emoji }, set: { v in update { design.emoji = v } }))
                        .textFieldStyle(.roundedBorder).frame(width: 70)
                    Text("oppure:").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 34, maximum: 34), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(FolderIcons.emojis, id: \.self) { e in
                        Text(e).font(.system(size: 20)).frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 6).fill(e == design.emoji ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08)))
                            .onTapGesture { update { design.emoji = e } }
                    }
                }
            case .image:
                HStack {
                    Button("Scegli un'immagine (JPEG, PNG, HEIC)…") { pickImage() }
                    if design.image != nil { Text("Immagine pronta").foregroundStyle(.green) }
                }
            }
        }
    }

    private var foldersPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            StepTitle(.folderIcons, "Quali cartelle vuoi colorare?", folders.isEmpty ? "Clicca quelle che vuoi." : "\(Fmt.count(folders.count, "scelta", "scelte")).") {
                Button("Scegli altre…") { pickFolders() }
                Button("Avanti") { Motion.run { styling = true; message = nil } }
                    .buttonStyle(.borderedProminent)
                    .disabled(folders.isEmpty)
            }
            DropTip(item: .folderIcons)
            if !suggestions.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(suggestions, id: \.self) { u in
                        let on = folders.contains(u)
                        HStack(spacing: 6) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 22, height: 22)
                            Text(u.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.06)))
                        .contentShape(Rectangle())
                        .onTapGesture { if on { folders.removeAll { $0 == u } } else { folders.append(u) } }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { if on { folders.removeAll { $0 == u } } else { folders.append(u) } }
                        .id("\(u.path)-\(tick)")
                    }
                }
            }
            ForEach(folders.filter { !suggestions.contains($0) }, id: \.self) { u in
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(Fmt.shortPath(u)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { folders.removeAll { $0 == u } } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless)
                }
            }
        }
        .padding(.top, 6)
    }

    private var recordsPane: some View {
        Fold("Cartelle già colorate", icon: "paintpalette", tint: SidebarItem.folderIcons.color, detail: Fmt.number(records.count)) {
            ForEach(records, id: \.self) { r in
                let u = URL(fileURLWithPath: r.path)
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: r.path)).resizable().frame(width: 28, height: 28)
                        .id("\(r.path)-\(tick)")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(u.lastPathComponent)
                        Text(Fmt.shortPath(u.deletingLastPathComponent())).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Rimetti normale") { reset([u]) }.controlSize(.small)
                    RevealButton(url: u)
                }
            }
        }
        .padding(.top, 10)
    }

    // MARK: Azioni

    private func update(_ change: () -> Void) {
        change()
        Motion.run(Motion.settle) { tick += 1 }
    }

    private func pickFolders() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.prompt = "Scegli"
        guard p.runModal() == .OK else { return }
        var refused: [String] = []
        for u in p.urls.map({ $0.standardizedFileURL }) {
            if let why = FolderIcons.refusal(u) { refused.append("\(u.lastPathComponent): \(why)") } else if !folders.contains(u) { folders.append(u) }
        }
        message = refused.isEmpty ? nil : "Non posso cambiare: " + refused.joined(separator: "; ")
    }

    private func pickImage() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .image]
        guard p.runModal() == .OK, let u = p.url, let img = NSImage(contentsOf: u) else { return }
        update { design.image = img }
    }

    private func applyAll() {
        let icon = FolderIcons.render(design, size: 1024)
        var ok = 0
        var errors: [String] = []
        for u in folders {
            if let e = FolderIcons.apply(icon, to: u) { errors.append("\(u.lastPathComponent): \(e)"); continue }
            ok += 1
            records.removeAll { $0.path == u.path }
            records.insert(FolderIcons.Record(path: u.path, date: Date()), at: 0)
        }
        FolderIcons.saveRecords(records)
        styling = false
        let cloud = folders.contains(where: FolderIcons.inICloud)
        message = "Icona applicata a \(ok) cartell\(ok == 1 ? "a" : "e")." + (errors.isEmpty ? "" : " Non riuscito: " + errors.joined(separator: "; ")) +
            (cloud ? " Nota: per le cartelle in iCloud l'icona resta su questo Mac, ma sugli altri dispositivi potresti vedere la cartella normale." : "")
        folders = []
        Motion.run(Motion.settle) { tick += 1 }
    }

    private func reset(_ urls: [URL]) {
        var ok = 0
        for u in urls where FolderIcons.apply(nil, to: u) == nil {
            ok += 1
            records.removeAll { $0.path == u.path }
        }
        FolderIcons.saveRecords(records)
        message = "Icona normale rimessa a \(ok) cartell\(ok == 1 ? "a" : "e")."
        Motion.run(Motion.settle) { tick += 1 }
    }
}
