import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Trascinamento di file e cartelle dal Finder dentro le sezioni (1.8.0).
// Trascinare non tocca mai nessun file: dice soltanto all'app su cosa lavorare.
// Poi ogni sezione mostra l'elenco e chiede conferma come sempre.

enum FileDrop {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func add(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
        var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
    }

    /// Legge gli indirizzi dei file trascinati (dal Finder o da altre app).
    static func load(_ providers: [NSItemProvider], done: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        let box = Box()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { box.add(url.standardizedFileURL) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            var seen = Set<String>()
            let unique = box.all.filter { seen.insert($0.path).inserted }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            done(unique)
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &d), d.boolValue else { return false }
        // Pacchetti (app, librerie): per l'utente sono «file», non cartelle.
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
    }

    static func split(_ urls: [URL]) -> (folders: [URL], files: [URL]) {
        var folders: [URL] = [], files: [URL] = []
        for u in urls where FileManager.default.fileExists(atPath: u.path) {
            if isFolder(u) { folders.append(u) } else { files.append(u) }
        }
        return (folders, files)
    }

    /// La cartella che contiene tutti i file (la più vicina in comune).
    static func commonParent(_ urls: [URL]) -> URL? {
        guard var parts = urls.first?.deletingLastPathComponent().pathComponents else { return nil }
        for u in urls.dropFirst() {
            let p = u.deletingLastPathComponent().pathComponents
            var n = 0
            while n < min(parts.count, p.count) && parts[n] == p[n] { n += 1 }
            parts = Array(parts.prefix(n))
        }
        guard !parts.isEmpty else { return nil }
        return URL(fileURLWithPath: NSString.path(withComponents: parts), isDirectory: true).standardizedFileURL
    }
}

extension SidebarItem {
    /// Cosa succede trascinando qui. nil = la sezione non accetta file (controlli su tutto il Mac).
    var dropHint: String? {
        switch self {
        case .organize: return "Rilascia: riordino questa cartella (o solo questi file)"
        case .rename: return "Rilascia: preparo i nomi nuovi per questi file o questa cartella"
        case .compress: return "Rilascia: cerco cosa comprimere solo qui"
        case .convert: return "Rilascia: cerco i formati vecchi solo qui"
        case .duplicates: return "Rilascia: cerco i doppioni solo qui dentro"
        case .large: return "Rilascia: cerco i file grandi solo qui dentro"
        case .apps: return "Rilascia: ti mostro queste app con i loro file"
        case .folderIcons: return "Rilascia: cartelle da colorare, o un'immagine per l'icona"
        case .overview, .health, .caches, .startup, .photos, .mail, .history, .safety: return nil
        }
    }

    /// Frase breve da mostrare nella sezione, così si sa che si può trascinare.
    var dropTip: String? {
        switch self {
        case .organize: return "Puoi anche trascinare qui una cartella o dei file dal Finder."
        case .rename: return "Puoi anche trascinare qui una cartella o dei file dal Finder."
        case .compress: return "Puoi anche trascinare qui una cartella o dei file: cerco solo lì."
        case .convert: return "Puoi anche trascinare qui una cartella o dei file dal Finder."
        case .duplicates: return "Puoi anche trascinare qui una o più cartelle: cerco i doppioni solo lì dentro, senza rifare l'analisi."
        case .large: return "Puoi anche trascinare qui una o più cartelle: cerco i file grandi solo lì dentro."
        case .apps: return "Puoi anche trascinare qui un'app (dalla cartella Applicazioni): te la mostro già selezionata, con i suoi file."
        case .folderIcons: return "Puoi anche trascinare qui le cartelle, oppure un'immagine da usare come icona."
        default: return nil
        }
    }
}

/// La frase «puoi anche trascinare qui…» con l'icona.
struct DropTip: View {
    let item: SidebarItem
    var body: some View {
        if let t = item.dropTip {
            HStack(spacing: 12) {
                Label(t, systemImage: "hand.draw")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                DiskMenu(item: item)
            }
        }
    }
}

/// Riquadro che appare mentre si trascina sopra una sezione.
struct DropOverlay: View {
    let text: String
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.accentColor.opacity(0.10))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc.fill").font(.system(size: 40)).foregroundStyle(Color.accentColor)
                Text(text).font(.title3.bold()).multilineTextAlignment(.center)
                Text("Non viene toccato nessun file: prima vedi l'elenco e decidi tu.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
        }
        .padding(10)
        .allowsHitTesting(false)
    }
}

/// Trascinamento dal Finder con l'evidenziazione sempre spenta a fine trascinamento (1.10.6).
/// Con `.onDrop(isTargeted:)` capitava che il riquadro «Rilascia…» restasse acceso sopra l'elenco
/// (Organizza, «Movies»): SwiftUI a volte non manda l'uscita dopo il rilascio o quando la vista cambia.
/// Qui lo spengo io: al rilascio, all'uscita, al primo clic o scroll e quando la finestra perde il fuoco.
struct FileDropDelegate: DropDelegate {
    @Binding var targeted: Bool
    let enabled: Bool
    let perform: ([URL]) -> Void

    func validateDrop(info: DropInfo) -> Bool { enabled && info.hasItemsConforming(to: [.fileURL]) }
    func dropEntered(info: DropInfo) { if validateDrop(info: info) { targeted = true } }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        if !validateDrop(info: info) { targeted = false; return DropProposal(operation: .forbidden) }
        return DropProposal(operation: .copy)
    }
    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard enabled else { return false }
        FileDrop.load(info.itemProviders(for: [.fileURL])) { urls in if !urls.isEmpty { perform(urls) } }
        return true
    }
}

/// Spegne un'evidenziazione di trascinamento rimasta accesa: durante un trascinamento vero non arrivano
/// né clic né scroll, quindi se ne arriva uno il trascinamento è finito.
struct StuckDropReset: ViewModifier {
    @Binding var targeted: Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { e in
                    if targeted { targeted = false }
                    return e
                }
            }
            .onDisappear {
                if let m = monitor { NSEvent.removeMonitor(m) }
                monitor = nil
                targeted = false
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in targeted = false }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in targeted = false }
    }
}

extension View {
    func resetsStuckDrop(_ targeted: Binding<Bool>) -> some View { modifier(StuckDropReset(targeted: targeted)) }
}

struct FileDropModifier: ViewModifier {
    let hint: String?
    let perform: ([URL]) -> Void
    @State private var targeted = false

    // Il bersaglio resta sempre montato (prima spariva quando la sezione non accettava file,
    // e un'evidenziazione accesa in quel momento non si spegneva più).
    func body(content: Content) -> some View {
        content
            .overlay { if targeted, let hint { DropOverlay(text: hint) } }
            .onDrop(of: [.fileURL], delegate: FileDropDelegate(targeted: $targeted, enabled: hint != nil, perform: perform))
            .resetsStuckDrop($targeted)
            .onChange(of: hint) { _, _ in targeted = false }
    }
}

extension View {
    /// Accetta file e cartelle trascinati dal Finder (nil = non accetta nulla).
    func fileDrop(hint: String?, perform: @escaping ([URL]) -> Void) -> some View {
        modifier(FileDropModifier(hint: hint, perform: perform))
    }
}

/// Voce della barra laterale che accetta file: rilasciando si apre la sezione con i file già dentro.
struct SidebarDropTarget: ViewModifier {
    let item: SidebarItem
    let perform: ([URL]) -> Void
    @State private var targeted = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if item.dropHint != nil {
            content
                .background(RoundedRectangle(cornerRadius: 6).fill(targeted ? Color.accentColor.opacity(0.3) : Color.clear))
                .onDrop(of: [.fileURL], delegate: FileDropDelegate(targeted: $targeted, enabled: true, perform: perform))
                .resetsStuckDrop($targeted)
        } else {
            content
        }
    }
}

/// Cosa è stato trascinato e dove (per le sezioni che tengono i dati nella vista).
struct PendingDrop: Equatable {
    let id = UUID()
    let item: SidebarItem
    let urls: [URL]
}

/// Ricerca di doppioni e file grandi solo nelle cartelle trascinate.
struct FolderScan {
    var roots: [URL]
    var large: [FileEntry] = []
    var duplicates: [DuplicateGroup] = []
    var filesExamined = 0
    var cloudOnly = 0

    var names: String { roots.map { FileManager.default.displayName(atPath: $0.path) }.joined(separator: ", ") }
    var duplicatesReclaimable: Int64 { duplicates.reduce(0) { $0 + $1.reclaimable } }

    mutating func remove(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        large.removeAll { urls.contains($0.url) }
        duplicates = duplicates.compactMap { g in
            let left = g.files.filter { !urls.contains($0.url) }
            return left.count > 1 ? DuplicateGroup(size: g.size, files: left) : nil
        }
    }
}

/// Riga in cima a Doppioni e File grandi quando si guarda solo una cartella trascinata.
struct FolderScanBar: View {
    @EnvironmentObject var model: AppModel
    let scan: FolderScan
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Solo in: \(scan.names)").font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                Text("\(scan.filesExamined) file esaminati" + (scan.cloudOnly > 0 ? " · \(scan.cloudOnly) solo su iCloud, non aperti" : "")
                    + (scan.roots.contains { ExternalDisk.isExternal($0.path) } ? " · doppioni cercati solo dentro lo stesso disco" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            DiskMenu(item: .duplicates)
            Button {
                model.folderScan = nil
            } label: {
                Label(model.report == nil ? "Chiudi" : "Torna a tutto il Mac", systemImage: "xmark.circle")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
    }
}

/// Mentre si cercano doppioni e file grandi nelle cartelle trascinate.
struct FolderScanProgress: View {
    @EnvironmentObject var model: AppModel
    var item: SidebarItem = .duplicates
    var body: some View {
        LazyList {
            StepColumn {
                StepHero(.working(item.icon, nil), item.color, "Cerco nelle tue cartelle", "Legge soltanto, non tocca nessun file.") {
                    Text(model.folderProgress).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Interrompi") { model.cancelScan() }.controlSize(.large)
                }
            }
        }
    }
}

// MARK: - Smistamento

@MainActor
extension AppModel {
    private func isBusy(_ item: SidebarItem) -> Bool {
        switch item {
        case .organize: return organizer.busy
        case .rename: return renamer.busy
        case .compress: return compressor.busy
        case .convert: return converter.busy
        case .duplicates, .large: return isScanning || folderScanning || isCleaning
        default: return false
        }
    }

    /// Arrivano dei file trascinati su una sezione: ognuna li usa a modo suo.
    func handleDrop(_ urls: [URL], for item: SidebarItem) {
        guard !urls.isEmpty, item.dropHint != nil else { return }
        // Disco che non si può usare: il motivo in cima alla sezione, uguale per tutte.
        ReadIssues.shared.text = nil
        if isBusy(item) {
            // Prima il rilascio veniva ignorato in silenzio.
            ReadIssues.shared.show("Sto ancora lavorando in questa sezione: aspetta che finisca, poi scegli di nuovo la cartella.", privacy: false)
            return
        }
        if item != .apps, let bad = urls.first(where: { ExternalDisk.refusal($0) != nil }), let why = ExternalDisk.refusal(bad) {
            ReadIssues.shared.show(why, privacy: ExternalDisk.needsPermission(bad.path))
            return
        }
        switch item {
        case .organize:
            UserDefaults.standard.set(OrgTab.riordina.rawValue, forKey: "organizza.scheda")
            if organizer.useDropped(urls) { organizer.collect(log: log) }
        case .rename:
            // Cartella trascinata: anche le sottocartelle (1.8.2).
            if urls.count == 1, FileDrop.isFolder(urls[0]) { renamer.recursive = true }
            renamer.use(urls)
        case .compress:
            compressor.scan(dropped: urls)
        case .convert:
            converter.recursive = true
            converter.use(urls)
        case .duplicates, .large:
            startFolderScan(urls)
        case .apps, .folderIcons:
            pendingDrop = PendingDrop(item: item, urls: urls)
        default:
            break
        }
    }

}
