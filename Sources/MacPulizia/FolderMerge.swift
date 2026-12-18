import Foundation
import SwiftUI
import AppKit
import Darwin

/// Unire le cartelle doppie di Documenti (es. «7. PERSONALE/Igna/Banche» dentro «4. FINANZA E FISCO/Banche»).
/// 1. L'app scrive la mappa delle cartelle (~/PuliziaMac/organizza/mappa-documenti.json): solo cartelle, numeri ed esempi.
/// 2. Claude in chat scrive proposta-mappa.json con le operazioni «da → a».
/// 3. L'app mostra l'anteprima, sposta senza mai sovrascrivere (« 2» se il nome c'è già), mette nel Cestino
///    le cartelle rimaste vuote e annota tutto in Cronologia (categoria «Unisci cartelle»), così si può ripristinare.
/// Il formato è descritto in docs/organizza-formato.md.
enum FolderMerge {
    static var root: URL { OrgFolder.documents.url }
    static var mapURL: URL { ChatHandoff.folder.appendingPathComponent("mappa-documenti.json") }
    static var proposalURL: URL { ChatHandoff.folder.appendingPathComponent("proposta-mappa.json") }
    static let category = "Unisci cartelle"
    static let maxDepth = 4
    static let maxEntries = 4000

    static let instructions = """
    ISTRUZIONI PER CLAUDE (cartelle doppie in Documenti)
    "cartelle" è l'albero di Documenti fino a 4 livelli: per ogni cartella il percorso, quanti file contiene (anche
    nelle sottocartelle), la dimensione e qualche nome di esempio. Trova le cartelle che parlano della stessa cosa
    in posti diversi (es. "7. PERSONALE/Igna/Banche" e "4. FINANZA E FISCO/Banche", "Utenze/Enel" e "Casa/Bollette luce",
    "Cartella Medica" e "Salute") e proponi dove riunirle, rispettando le cartelle numerate di Ignazio.
    Scrivi accanto il file proposta-mappa.json:
    { "versione": 1, "tipo": "mappa", "operazioni": [
      { "da": "7. PERSONALE/Igna/Banche", "a": "4. FINANZA E FISCO/Banche", "modo": "unisci", "motivo": "Stesso argomento" } ] }
    - "da" e "a" sono percorsi relativi a Documenti, scritti esattamente come nella mappa (per "a" anche una cartella nuova).
    - "unisci": il contenuto di "da" va dentro "a" (le sottocartelle con lo stesso nome si uniscono).
    - "sposta": "da" diventa "a" (serve anche per rinominare una cartella). Se "a" esiste già, l'app unisce.
    - Le operazioni si fanno in ordine. Non mettere "a" dentro "da". Non toccare le cartelle con "progetto": true.
    Non spostare né cancellare nulla: lo fa l'app dopo l'approvazione di Ignazio (si annulla da Cronologia).
    """

    // MARK: Mappa (sola lettura)

    struct MapEntry: Codable {
        let percorso: String
        let livello: Int
        var file = 0
        var dimensione: Int64 = 0
        var sottocartelle = 0
        var esempi: [String] = []
        var soloICloud: Int? = nil
        var progetto: Bool? = nil
    }
    struct Map: Codable {
        let versione: Int
        let tipo: String
        let cartella: String
        let creato: String
        let istruzioni: String
        let cartelle: [MapEntry]
        let troncata: Bool
    }

    static func buildMap() -> Map {
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey,
                                      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        var entries: [String: MapEntry] = [:]
        var order: [String] = []
        var truncated = false
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in en {
                let path = u.standardizedFileURL.path
                guard path.hasPrefix(rootPath + "/") else { continue }
                let comps = String(path.dropFirst(rootPath.count + 1)).split(separator: "/").map(String.init)
                let v = try? u.resourceValues(forKeys: Set(keys))
                if Safety.isProtected(u) { en.skipDescendants(); continue }
                if v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true {
                    if comps.count > maxDepth { continue }
                    let rel = comps.joined(separator: "/")
                    if entries.count >= maxEntries { truncated = true; en.skipDescendants(); continue }
                    var e = MapEntry(percorso: rel, livello: comps.count)
                    if Renamer.isProject(u) { e.progetto = true; en.skipDescendants() }
                    entries[rel] = e
                    order.append(rel)
                    if comps.count > 1 { entries[comps.dropLast().joined(separator: "/")]?.sottocartelle += 1 }
                    continue
                }
                if u.lastPathComponent == ".DS_Store" { continue }
                let size = Int64(v?.fileSize ?? 0)
                let cloud = Safety.isCloudOnly(u, values: v)
                let dirs = comps.count - 1
                guard dirs >= 1 else { continue }
                for n in 1...min(dirs, maxDepth) {
                    let key = comps[0..<n].joined(separator: "/")
                    guard entries[key] != nil else { continue }
                    entries[key]!.file += 1
                    entries[key]!.dimensione += size
                    if cloud { entries[key]!.soloICloud = (entries[key]!.soloICloud ?? 0) + 1 }
                }
                let parent = comps[0..<min(dirs, maxDepth)].joined(separator: "/")
                if (entries[parent]?.esempi.count ?? 5) < 5 { entries[parent]!.esempi.append(u.lastPathComponent) }
            }
        }
        return Map(versione: 1, tipo: "mappa", cartella: rootPath, creato: ISO8601DateFormatter().string(from: Date()),
                   istruzioni: instructions, cartelle: order.compactMap { entries[$0] }, troncata: truncated)
    }

    static func exportMap() -> Result<(URL, Int), HandoffError> {
        let map = buildMap()
        do {
            try FileManager.default.createDirectory(at: ChatHandoff.folder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try enc.encode(map).write(to: mapURL, options: .atomic)
            try? FileManager.default.removeItem(at: proposalURL)
            return .success((mapURL, map.cartelle.count))
        } catch {
            return .failure(HandoffError(error.localizedDescription))
        }
    }

    // MARK: Proposta

    struct Op: Codable { let da: String; let a: String; var modo: String? = nil; var motivo: String? = nil }
    struct Proposal: Codable { let versione: Int?; let tipo: String?; let operazioni: [Op] }

    /// Un'operazione controllata e pronta da mostrare.
    struct Planned: Identifiable {
        let id: Int
        let da: String
        let a: String
        let motivo: String
        /// true = «a» esiste già e i contenuti si uniscono; false = la cartella si sposta (o si rinomina) intera.
        var merge: Bool
        var files: [URL] = []
        var size: Int64 = 0
        var cloudOnly = 0
        var problem: String?
        var include = true
    }

    /// Percorso relativo controllato: niente "..", niente parti vuote. nil se non valido.
    /// Gli spazi dentro i nomi restano (es. «eBike » con lo spazio finale): li gestisce `resolve`.
    static func clean(_ rel: String) -> String? {
        let parts = rel.split(separator: "/").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let trimmed = parts.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty, !trimmed.contains(".."), !trimmed.contains("."),
              !parts.contains(where: { $0.contains(":") }) else { return nil }
        return parts.joined(separator: "/")
    }

    /// Forma di confronto di un nome: Unicode NFC, senza spazi all'inizio e alla fine.
    static func key(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Trova la cartella anche se il nome sul disco differisce per NFC/NFD, spazi all'inizio o alla fine
    /// (es. «eBike » sul disco e «eBike» nella proposta) o, se c'è una sola corrispondenza, maiuscole.
    /// Le parti che non esistono (arrivo nuovo) si creano senza spazi ai bordi.
    static func resolve(_ rel: String) -> URL {
        var u = root
        for part in rel.split(separator: "/").map(String.init) {
            let direct = u.appendingPathComponent(part)
            if FileManager.default.fileExists(atPath: direct.path) { u = direct; continue }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []
            let k = key(part)
            if let m = names.first(where: { key($0) == k }) {
                u = u.appendingPathComponent(m)
            } else {
                let ci = names.filter { key($0).compare(k, options: [.caseInsensitive]) == .orderedSame }
                u = u.appendingPathComponent(ci.count == 1 ? ci[0] : k)
            }
        }
        return u
    }

    static func isDir(_ u: URL) -> Bool {
        var st = stat()
        return lstat(u.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// Perché un'operazione non si può fare (nil = si può).
    static func problem(da: URL, a: URL) -> String? {
        let r = root.standardizedFileURL.path
        let dp = da.standardizedFileURL.path, ap = a.standardizedFileURL.path
        guard dp.hasPrefix(r + "/"), ap.hasPrefix(r + "/") else { return "Fuori da Documenti" }
        guard isDir(da) else { return "La cartella di partenza non c'è (più)" }
        if dp == ap { return "Partenza e arrivo sono la stessa cartella" }
        if ap.hasPrefix(dp + "/") { return "L'arrivo è dentro la cartella di partenza" }
        if Safety.isProtected(da) || Safety.isProtected(a) { return "Cartella protetta" }
        if Renamer.isProject(da) { return "È un progetto (programmi, siti…): non si tocca" }
        if FileManager.default.fileExists(atPath: a.path) && !isDir(a) { return "All'arrivo c'è un file con quel nome" }
        return nil
    }

    /// I file (e i pacchetti, come unità) dentro una cartella, senza .DS_Store.
    static func items(in dir: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true { continue }
            if u.lastPathComponent == ".DS_Store" || u.lastPathComponent == ".localized" { continue }
            out.append(u)
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func readProposal() -> Result<[Op], HandoffError> {
        guard let data = try? Data(contentsOf: proposalURL) else {
            return .failure(HandoffError("Non trovo ancora la proposta di Claude (proposta-mappa.json in PuliziaMac/organizza)."))
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            return .failure(HandoffError("La proposta non è nel formato giusto: chiedi a Claude di riscriverla."))
        }
        return .success(p.operazioni)
    }

    /// Controlla le operazioni e conta i file (sola lettura).
    static func plan(_ ops: [Op]) -> [Planned] {
        var out: [Planned] = []
        for op in ops {
            let id = out.count
            guard let d = clean(op.da), let t = clean(op.a) else {
                out.append(Planned(id: id, da: op.da, a: op.a, motivo: op.motivo ?? "", merge: false, problem: "Percorso non valido", include: false))
                continue
            }
            let da = resolve(d), a = resolve(t)
            var p = Planned(id: id, da: d, a: t, motivo: op.motivo ?? "", merge: isDir(a))
            // Se un'operazione precedente porta qui «da», la cartella ci sarà al momento giusto.
            let movedBefore = out.contains { $0.include && $0.problem == nil && (t == $0.a || d.hasPrefix($0.a + "/") || d == $0.a) }
            if let why = problem(da: da, a: a), !(movedBefore && why.hasPrefix("La cartella di partenza")) {
                p.problem = why
                p.include = false
            }
            if p.problem == nil {
                p.files = items(in: da)
                let keys: Set<URLResourceKey> = [.fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
                for f in p.files {
                    let v = try? f.resourceValues(forKeys: keys)
                    p.size += Int64(v?.fileSize ?? 0)
                    if Safety.isCloudOnly(f, values: v) { p.cloudOnly += 1 }
                }
            }
            out.append(p)
        }
        return out
    }

    // MARK: Unione (annullabile)

    /// «nome 2.pdf», «nome 3.pdf»… se il nome è già occupato.
    static func uniqueSpaced(_ dir: URL, name: String) -> URL {
        let fm = FileManager.default
        var dest = dir.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: dest.path) || (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != nil {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return dest
    }

    /// Mette nel Cestino la cartella se non contiene più file (solo .DS_Store e cartelle vuote). Mai Documenti stessa.
    @discardableResult
    static func trashIfEmpty(_ d: URL) -> Bool {
        let r = root.standardizedFileURL.path
        guard d.standardizedFileURL.path.hasPrefix(r + "/"), isDir(d), items(in: d).isEmpty else { return false }
        return (try? FileManager.default.trashItem(at: d, resultingItemURL: nil)) != nil
    }

    /// Esegue le operazioni in ordine. `progress(i, nome)` è chiamato per ogni file (stesso ordine di `files`).
    static func apply(_ ops: [Planned], operationID: UUID, progress: (Int, String) -> Void) -> CleanupResult {
        let fm = FileManager.default
        var result = CleanupResult()
        let date = Date()
        var counter = 0
        for op in ops where op.include {
            let da = resolve(op.da), a = resolve(op.a)
            if let why = problem(da: da, a: a) {
                for f in op.files {
                    progress(counter, f.lastPathComponent); counter += 1
                    result.failed.append(FailedItem(item: CleanupItem(url: f, size: 0, category: .largeFile, reason: op.a), reason: why))
                }
                continue
            }
            if !isDir(a) {
                // L'arrivo non c'è: la cartella si sposta (o si rinomina) intera, in un colpo solo.
                for f in op.files { progress(counter, f.lastPathComponent); counter += 1 }
                do {
                    try fm.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: da, to: a)
                    result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: da.path,
                                                 trashPath: a.path, size: op.size, category: category))
                } catch {
                    result.failed.append(FailedItem(item: CleanupItem(url: da, size: op.size, category: .largeFile, reason: op.a),
                                                    reason: error.localizedDescription))
                }
                continue
            }
            // L'arrivo c'è: file per file, con le stesse sottocartelle, senza sovrascrivere.
            let base = da.standardizedFileURL.path
            for f in items(in: da) {
                progress(counter, f.lastPathComponent); counter += 1
                let rel = String(f.standardizedFileURL.path.dropFirst(base.count + 1))
                let sub = (rel as NSString).deletingLastPathComponent
                let dir = sub.isEmpty ? a : a.appendingPathComponent(sub, isDirectory: true)
                var size: Int64 = 0
                if let v = try? f.resourceValues(forKeys: [.fileSizeKey]) { size = Int64(v.fileSize ?? 0) }
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    let dest = uniqueSpaced(dir, name: f.lastPathComponent)
                    try fm.moveItem(at: f, to: dest)
                    result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.path,
                                                 trashPath: dest.path, size: size, category: category))
                } catch {
                    result.failed.append(FailedItem(item: CleanupItem(url: f, size: size, category: .largeFile, reason: op.a),
                                                    reason: error.localizedDescription))
                }
            }
            trashIfEmpty(da)
        }
        return result
    }

    /// I file come «OrgFile» per l'animazione: vanno nella cartella principale dell'arrivo.
    static func showFiles(_ ops: [Planned]) -> [OrgFile] {
        var out: [OrgFile] = []
        for op in ops where op.include && op.problem == nil {
            let parts = op.a.split(separator: "/").map(String.init)
            for f in op.files {
                out.append(OrgFile(id: out.count, url: f, size: 0, modified: nil, kind: "", macro: parts.first ?? op.a,
                                   mini: parts.dropFirst().joined(separator: " › ")))
            }
        }
        return out
    }
}

// MARK: Modello

@MainActor
final class MergeModel: ObservableObject {
    enum Phase { case idle, working, ready, applying }
    @Published var phase: Phase = .idle
    @Published var ops: [FolderMerge.Planned] = []
    @Published var message: String?
    @Published var progress = ""
    @Published var show: MoveShow?
    @Published var lastResult: CleanupResult?
    /// La mappa è stata scritta: ora si aspetta la proposta di Claude.
    @Published var exported = false

    static let chatPhrase = "Ho esportato la mappa di Documenti, trovami le cartelle doppie"
    var proposalExists: Bool { FileManager.default.fileExists(atPath: FolderMerge.proposalURL.path) }

    var busy: Bool { phase == .working || phase == .applying }
    var chosen: [FolderMerge.Planned] { ops.filter { $0.include && $0.problem == nil } }
    var fileCount: Int { chosen.reduce(0) { $0 + $1.files.count } }

    func exportMap() {
        phase = .working
        progress = "Leggo le cartelle di Documenti…"
        message = nil
        Task.detached(priority: .userInitiated) {
            let r = FolderMerge.exportMap()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.phase = self.ops.isEmpty ? .idle : .ready
                self.progress = ""
                switch r {
                case .success((_, let n)):
                    self.exported = true
                    self.message = "Mappa pronta: \(n) cartelle (solo i nomi, nessun file viene letto)."
                case .failure(let e):
                    self.message = "Non sono riuscito a scrivere la mappa: \(e.text)"
                }
            }
        }
    }

    func importProposal() {
        switch FolderMerge.readProposal() {
        case .failure(let e):
            message = e.text
        case .success(let list):
            phase = .working
            progress = "Controllo la proposta…"
            lastResult = nil
            Task.detached(priority: .userInitiated) {
                let planned = FolderMerge.plan(list)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.ops = planned
                    self.exported = false
                    self.phase = .ready
                    self.progress = ""
                    let bad = planned.filter { $0.problem != nil }.count
                    self.message = planned.isEmpty ? "Claude non ha trovato cartelle doppie." : (bad > 0 ? "\(bad) operazioni non si possono fare: il motivo è scritto sotto." : nil)
                }
            }
        }
    }

    func startPreview() {
        let s = MoveShow(mode: .preview, toMove: FolderMerge.showFiles(chosen), toTrash: [], unified: false,
                         sourceName: "Documenti", byClaude: true)
        show = s
        s.runPreview()
    }

    func closeShow() {
        show?.stop()
        show = nil
    }

    func apply(into app: AppModel) {
        let list = chosen
        guard !list.isEmpty else { return }
        phase = .applying
        show?.stop()
        let live = MoveShow(mode: .live, toMove: FolderMerge.showFiles(list), toTrash: [], unified: false,
                            sourceName: "Documenti", byClaude: true)
        show = live
        let pace = live.pace
        let total = list.reduce(0) { $0 + $1.files.count }
        let opID = UUID()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = FolderMerge.apply(list, operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    if i % max(1, total / 200) == 0 { self?.progress = "Unisco \(i + 1) di \(total) · \(name)" }
                    live.launch(i)
                }
                pace.wait()
            }
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: result.moved)
                CleanupLog.save(app.log)
                guard let self else { return }
                self.lastResult = result
                self.ops = []
                self.exported = false
                self.phase = .idle
                self.progress = ""
                var text = "Fatto: \(list.count) cartelle sistemate."
                if !result.failed.isEmpty { text += " \(result.failed.count) file lasciati dove erano." }
                text += " Le cartelle rimaste vuote sono nel Cestino. Per annullare: «Cronologia e ripristino»."
                self.message = text
                DispatchQueue.main.asyncAfter(deadline: .now() + MoveShow.flightTime + 0.1) {
                    live.finish(summary: text)
                }
            }
        }
    }
}

// MARK: Riquadro in Organizza

struct MergeBox: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var merge: MergeModel
    @State private var confirm = false

    private var hasOps: Bool { !merge.ops.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StepCard(n: 1, title: "Prepara la mappa delle cartelle", done: merge.exported || hasOps) {
                if merge.exported || hasOps {
                    HStack {
                        Text("Fatto. L'app ha scritto solo i nomi delle cartelle di Documenti, nessun file è stato letto.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Ricomincia") { merge.exported = false; merge.ops = []; merge.message = nil }
                            .buttonStyle(.link).disabled(merge.busy)
                    }
                } else {
                    Text("L'app scrive l'elenco delle cartelle di Documenti (solo nomi e numero di file). Non legge e non sposta niente.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        Button { merge.exportMap() } label: { Label("Prepara la mappa", systemImage: "map") }
                            .buttonStyle(.borderedProminent)
                            .disabled(merge.busy)
                        Spacer()
                        if merge.proposalExists {
                            Button("Carica l'ultima proposta") { merge.importProposal() }
                                .buttonStyle(.link).disabled(merge.busy)
                                .help("Claude ha già scritto una proposta: caricala senza rifare la mappa")
                        }
                    }
                }
            }
            StepCard(n: 2, title: "Chiedi a Claude", done: hasOps, active: merge.exported || hasOps) {
                if hasOps {
                    Text("Proposta di Claude caricata.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Scrivi a Claude nella chat del progetto:").font(.callout)
                    ChatPhrase(text: MergeModel.chatPhrase)
                    Button { merge.importProposal() } label: {
                        Label("Claude ha finito: carica la proposta", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(merge.busy)
                }
            }
            StepCard(n: 3, title: "Controlla e unisci", active: hasOps) {
                Text("Ogni riga sposta una cartella dentro un'altra. Togli la spunta a quelle che non vuoi. Nessun file viene sovrascritto e le cartelle rimaste vuote vanno nel Cestino.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(merge.ops) { op in opRow(op) }
                HStack {
                    Spacer()
                    Button { merge.startPreview() } label: { Label("Anteprima animata", systemImage: "play.circle.fill") }
                        .disabled(merge.busy || merge.chosen.isEmpty)
                    Button { confirm = true } label: {
                        Label("Unisci \(merge.chosen.count) cartelle (\(merge.fileCount) file)", systemImage: "arrow.triangle.merge")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(merge.busy || merge.chosen.isEmpty)
                }
            }
            if merge.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(merge.progress).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let m = merge.message {
                InfoBox(icon: m.hasPrefix("Fatto") ? "checkmark.circle" : "info.circle", text: m,
                        tint: m.hasPrefix("Non") || m.contains("non si possono") ? .orange : .green)
            }
        }
        .sheet(isPresented: Binding(get: { merge.show != nil },
                                    set: { if !$0 && !(merge.show?.mode == .live && merge.show?.finished == false) { merge.closeShow() } })) {
            if let s = merge.show {
                MoveShowView(show: s, onApply: s.mode == .preview ? { merge.apply(into: model) } : nil, onClose: { merge.closeShow() })
                    .interactiveDismissDisabled(s.mode == .live)
            }
        }
        .alert("Unire \(merge.chosen.count) cartelle?", isPresented: $confirm) {
            Button("Annulla", role: .cancel) {}
            Button("Unisci") { merge.apply(into: model) }
        } message: {
            Text("\(merge.fileCount) file cambiano cartella dentro Documenti. Nessun file viene sovrascritto: se un nome c'è già, il nuovo prende « 2». Le cartelle rimaste vuote vanno nel Cestino. Si annulla da «Cronologia e ripristino».")
        }
    }

    private func opRow(_ op: FolderMerge.Planned) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(get: { op.include }, set: { v in
                if let i = merge.ops.firstIndex(where: { $0.id == op.id }) { merge.ops[i].include = v }
            }))
            .labelsHidden().toggleStyle(.checkbox)
            .disabled(op.problem != nil || merge.busy)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(op.da).lineLimit(1).truncationMode(.head)
                    Image(systemName: "arrow.right").foregroundStyle(.teal)
                    Text(op.a).bold().lineLimit(1).truncationMode(.head)
                }
                .font(.callout)
                Group {
                    if let p = op.problem {
                        Text(p).foregroundStyle(.orange)
                    } else {
                        Text((op.merge ? "Unisce nella cartella che c'è già" : "Sposta la cartella intera (o la rinomina)")
                             + " · \(op.files.count) file · \(Fmt.bytes(op.size))"
                             + (op.cloudOnly > 0 ? " · \(op.cloudOnly) solo su iCloud (si spostano così come sono)" : "")
                             + (op.motivo.isEmpty ? "" : " · \(op.motivo)"))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if op.problem == nil {
                RevealButton(url: FolderMerge.resolve(op.da))
            }
        }
        .padding(.vertical, 2)
    }
}
