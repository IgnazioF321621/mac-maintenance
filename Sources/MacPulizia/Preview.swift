import SwiftUI
import AppKit
import Quartz
import UniformTypeIdentifiers
import CryptoKit

// MARK: Anteprima dei file (come la barra spaziatrice nel Finder) e filtro per tipo

/// Tipi di file per il filtro dell'anteprima.
enum FileKind: String, CaseIterable, Identifiable, Hashable {
    case pdf, immagini, video, documenti, audio, archivi, altro
    var id: String { rawValue }

    var label: String {
        switch self {
        case .pdf: return "PDF"
        case .immagini: return "Immagini"
        case .video: return "Video"
        case .documenti: return "Documenti"
        case .audio: return "Audio"
        case .archivi: return "Archivi"
        case .altro: return "Altro"
        }
    }

    var icon: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .immagini: return "photo"
        case .video: return "film"
        case .documenti: return "doc.text"
        case .audio: return "music.note"
        case .archivi: return "archivebox"
        case .altro: return "questionmark.folder"
        }
    }

    static let documentExts: Set<String> = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
                                            "odt", "ods", "odp", "rtf", "rtfd", "txt", "md", "csv", "html", "htm",
                                            "epub", "mobi", "eml", "msg", "xml", "json"]
    static let archiveExts: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "pkg"]

    static func of(_ url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if documentExts.contains(ext) { return .documenti }
        if archiveExts.contains(ext) { return .archivi }
        guard let t = UTType(filenameExtension: ext) else { return .altro }
        if t.conforms(to: .pdf) { return .pdf }
        if t.conforms(to: .image) { return .immagini }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return .video }
        if t.conforms(to: .audio) { return .audio }
        if t.conforms(to: .archive) || t.conforms(to: .diskImage) { return .archivi }
        if t.conforms(to: .text) || t.conforms(to: .spreadsheet) || t.conforms(to: .presentation) { return .documenti }
        return .altro
    }

    /// Vuoto = nessun filtro (tutti i tipi).
    static func matches(_ url: URL, _ chosen: Set<FileKind>) -> Bool {
        chosen.isEmpty || chosen.contains(of(url))
    }
}

/// Chi chiede l'anteprima: unico per tutta l'app, così ogni riga può aprirla senza altro.
final class PreviewCenter: ObservableObject {
    static let shared = PreviewCenter()

    struct Request: Identifiable {
        let id = UUID()
        let urls: [URL]
        var index: Int
        /// Copie una accanto all'altra (doppioni e file simili).
        let compare: Bool
    }

    @Published var request: Request?
    /// I file messi da parte per confrontarli (da qualsiasi sezione).
    @Published var basket: [URL] = []
    static let maxCompare = 4

    func toggleBasket(_ url: URL) {
        if let i = basket.firstIndex(of: url) { basket.remove(at: i) } else { basket.append(url) }
    }

    func show(_ url: URL) { show([url], at: 0) }

    func show(_ urls: [URL], at index: Int = 0) {
        guard !urls.isEmpty else { return }
        request = Request(urls: urls, index: min(max(index, 0), urls.count - 1), compare: false)
    }

    func compare(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        request = Request(urls: urls, index: 0, compare: urls.count > 1)
    }
}

/// L'occhio accanto a un file: apre l'anteprima dentro l'app.
struct PreviewButton: View {
    let url: URL
    var list: [URL]? = nil
    var body: some View {
        Button {
            if let list, let i = list.firstIndex(of: url) {
                PreviewCenter.shared.show(list, at: i)
            } else {
                PreviewCenter.shared.show(url)
            }
        } label: {
            Image(systemName: "eye")
        }
        .buttonStyle(.borderless)
        .help("Anteprima: guarda il file senza aprirlo")
    }
}

/// «Confronta»: le copie una accanto all'altra.
struct CompareButton: View {
    let urls: [URL]
    var body: some View {
        Button {
            PreviewCenter.shared.compare(urls)
        } label: {
            Label("Confronta", systemImage: "rectangle.split.2x1")
        }
        .controlSize(.small)
        .help("Guarda le copie una accanto all'altra prima di decidere")
    }
}

/// Mette un file tra quelli da confrontare (si confrontano anche file di sezioni diverse).
struct BasketButton: View {
    let url: URL
    @ObservedObject private var center = PreviewCenter.shared
    var body: some View {
        let on = center.basket.contains(url)
        Button {
            center.toggleBasket(url)
        } label: {
            Image(systemName: on ? "rectangle.on.rectangle.circle.fill" : "rectangle.on.rectangle")
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.borderless)
        .help(on ? "Togli dal confronto" : "Aggiungi al confronto: scegli 2 o più file e confrontali affiancati")
    }
}

/// La barra in basso con i file scelti da confrontare.
struct CompareBar: View {
    @ObservedObject var center = PreviewCenter.shared
    @State private var targeted = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.circle.fill").foregroundStyle(Color.accentColor)
            Text(center.basket.count == 1 ? "1 file da confrontare: scegline almeno un altro" : "\(center.basket.count) file da confrontare")
                .font(.headline)
            Text(center.basket.map(\.lastPathComponent).joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer()
            Button {
                center.compare(center.basket)
            } label: {
                Label("Confronta", systemImage: "rectangle.split.2x1")
            }
            .buttonStyle(.borderedProminent)
            .disabled(center.basket.count < 2)
            Button("Svuota") { center.basket = [] }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
        }
        .help("Puoi trascinare qui altri file dal Finder per confrontarli")
        // File trascinati dal Finder: si aggiungono al confronto (le cartelle no).
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            FileDrop.load(providers) { urls in
                for u in FileDrop.split(urls).files where !center.basket.contains(u) { center.basket.append(u) }
            }
            return true
        }
    }
}

/// La vista Quick Look di macOS dentro SwiftUI.
struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v: QLPreviewView = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        v.autostarts = true
        v.shouldCloseWithWindow = true
        v.previewItem = url as NSURL
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) as URL? != url {
            v.previewItem = url as NSURL
        }
    }
}

/// Il foglio dell'anteprima: un file alla volta con le frecce, oppure le copie affiancate.
struct PreviewSheet: View {
    @State var request: PreviewCenter.Request
    let onClose: () -> Void
    @State private var verdict: String?

    /// Confronta il contenuto byte per byte (solo lettura). Dice se i file sono identici.
    static func sameContent(_ urls: [URL]) -> String {
        if urls.contains(where: { Safety.isCloudOnly($0) }) {
            return "Alcuni file sono solo su iCloud: scaricali per sapere se il contenuto è identico."
        }
        let sizes = urls.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1 }
        if Set(sizes).count > 1 { return "Contenuto diverso (dimensioni diverse)." }
        let hashes = urls.map { hash($0) }
        if hashes.contains(where: { $0 == nil }) { return "Non riesco a leggere uno dei file per confrontarlo." }
        return Set(hashes).count == 1
            ? "Contenuto identico: sono copie esatte, byte per byte."
            : "Contenuto diverso: stessa dimensione, ma dentro non sono uguali."
    }

    private static func hash(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            // A fine file read(upToCount:) restituisce nil oppure dati vuoti: in entrambi i casi ho finito.
            let d: Data?
            do { d = try h.read(upToCount: 1 << 20) } catch { return nil }
            guard let d, !d.isEmpty else { break }
            hasher.update(data: d)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if request.compare {
                HStack(spacing: 1) {
                    ForEach(Array(request.urls.prefix(PreviewCenter.maxCompare).enumerated()), id: \.offset) { _, u in
                        VStack(spacing: 4) {
                            QuickLookView(url: u)
                            info(u).padding(.horizontal, 8).padding(.bottom, 6)
                        }
                        .frame(maxWidth: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor))
                    }
                }
                if request.urls.count > PreviewCenter.maxCompare {
                    Text("Mostro i primi \(PreviewCenter.maxCompare) file su \(request.urls.count).")
                        .font(.caption).foregroundStyle(.secondary).padding(6)
                }
            } else {
                QuickLookView(url: current)
                    .id(current)
                Divider()
                info(current).padding(8)
            }
        }
        .task(id: request.compare) {
            guard request.compare else { return }
            let urls = Array(request.urls.prefix(PreviewCenter.maxCompare))
            verdict = "Controllo il contenuto…"
            let v = await Task.detached(priority: .userInitiated) { PreviewSheet.sameContent(urls) }.value
            verdict = v
        }
        .frame(minWidth: request.compare ? 980 : 760, idealWidth: request.compare ? 1200 : 900,
               minHeight: 560, idealHeight: 700)
    }

    private var current: URL { request.urls[request.index] }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: request.compare ? "rectangle.split.2x1" : "eye").foregroundStyle(Color.accentColor)
            Text(request.compare ? "Confronto di \(min(request.urls.count, PreviewCenter.maxCompare)) file" : current.lastPathComponent)
                .font(.headline).lineLimit(1).truncationMode(.middle)
            if request.compare, let verdict {
                Text(verdict).font(.callout.bold())
                    .foregroundStyle(verdict.hasPrefix("Contenuto identico") ? .green : (verdict.hasPrefix("Contenuto diverso") ? .orange : .secondary))
            }
            Spacer()
            if !request.compare && request.urls.count > 1 {
                Text("\(request.index + 1) di \(request.urls.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Button { request.index -= 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(request.index == 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help("File precedente (freccia ←)")
                Button { request.index += 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(request.index >= request.urls.count - 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help("File successivo (freccia →)")
            }
            if !request.compare {
                Button("Mostra nel Finder") { AppModel.revealInFinder(current) }
            }
            Button("Chiudi") { onClose() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
    }

    private func info(_ u: URL) -> some View {
        let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return VStack(spacing: 2) {
            if request.compare {
                Text(u.lastPathComponent).font(.callout.bold()).lineLimit(1).truncationMode(.middle)
            }
            Text([v?.fileSize.map { Fmt.bytes(Int64($0)) }, v?.contentModificationDate.map { "modificato " + Fmt.date($0) },
                  Fmt.shortPath(u.deletingLastPathComponent())].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
    }
}

/// La barra dei tipi di file: tocchi un tipo per vedere solo quelli (anche più di uno).
struct KindFilterBar: View {
    @Binding var chosen: Set<FileKind>
    /// Tutti gli indirizzi dell'elenco, per contare i tipi.
    let urls: [URL]
    /// Gli indirizzi visibili con il filtro attuale, per «Sfoglia le anteprime».
    let visible: [URL]

    var body: some View {
        let counts = Dictionary(grouping: urls, by: FileKind.of).mapValues(\.count)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                chip(label: "Tutti", icon: "square.grid.2x2", count: urls.count, on: chosen.isEmpty) { chosen = [] }
                ForEach(FileKind.allCases.filter { (counts[$0] ?? 0) > 0 }) { k in
                    chip(label: k.label, icon: k.icon, count: counts[k] ?? 0, on: chosen.contains(k)) {
                        if chosen.contains(k) { chosen.remove(k) } else { chosen.insert(k) }
                    }
                }
                Spacer(minLength: 8)
                Button {
                    PreviewCenter.shared.show(visible)
                } label: {
                    Label("Sfoglia le anteprime (\(visible.count))", systemImage: "eye")
                }
                .disabled(visible.isEmpty)
                .help("Guarda i file uno dopo l'altro con le frecce ← →")
            }
            if !chosen.isEmpty {
                Text("Il filtro cambia solo cosa vedi: le spunte e le scelte sugli altri file restano come sono.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chip(label: String, icon: String, count: Int, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(label)
                Text("\(count)").monospacedDigit().foregroundStyle(on ? .white.opacity(0.85) : .secondary)
            }
            .font(.caption.bold())
            .padding(.horizontal, 9).padding(.vertical, 5)
            .foregroundStyle(on ? .white : .primary)
            .background(Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
