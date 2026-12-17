import Foundation
import SwiftUI
import AppKit

@MainActor
final class RenameModel: ObservableObject {
    enum Phase { case idle, collecting, ready, applying }
    enum Source: Hashable { case folder(OrgFolder), custom(URL) }

    @Published var source: Source = .folder(.downloads)
    @Published var recursive = false
    @Published var style: RenameStyle = .enteFirst { didSet { refreshNames() } }
    @Published var files: [RenFile] = []
    @Published var phase: Phase = .idle
    @Published var skipped = 0
    /// File che sono solo in iCloud: si possono scaricare e poi rinominare.
    @Published var cloudOnly: [URL] = []
    @Published var downloadingCloud = false
    var skippedCloud: Int { cloudOnly.count }
    @Published var tooMany = false
    @Published var message: String?
    @Published var lastResult: CleanupResult?
    @Published var claudeUsed = false
    @Published var showConfirm = false
    @Published var includeExcerpt = true
    @Published var progress = ""
    /// File scelti a mano (invece di una cartella intera).
    @Published var picked: [URL]?

    var root: URL {
        switch source {
        case .folder(let f): return f.url
        case .custom(let u): return u
        }
    }
    var sourceLabel: String {
        if let picked { return picked.count == 1 ? picked[0].lastPathComponent : "\(picked.count) file scelti" }
        switch source {
        case .folder(let f): return f.rawValue
        case .custom(let u): return u.lastPathComponent
        }
    }
    var toRename: [RenFile] { files.filter { $0.include && !$0.unchanged } }
    var alreadyOK: Int { files.filter { $0.unchanged }.count }
    var busy: Bool { phase == .collecting || phase == .applying }

    // MARK: Scelta

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Scegli"
        panel.message = "Scegli una cartella, oppure uno o più file da rinominare."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls.map { $0.standardizedFileURL }
        var isDir: ObjCBool = false
        if urls.count == 1, FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDir), isDir.boolValue {
            if let r = Renamer.refusal(forRoot: urls[0]) { message = r; return }
            picked = nil
            source = .custom(urls[0])
        } else {
            let files = urls.filter { u in
                var d: ObjCBool = false
                return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && !d.boolValue
            }
            guard !files.isEmpty else { message = "Scegli una sola cartella, oppure dei file."; return }
            picked = files
            source = .custom(files[0].deletingLastPathComponent())
        }
        reset()
        collect()
    }

    func reset() {
        files = []; phase = .idle; lastResult = nil; message = nil; claudeUsed = false
    }

    // MARK: Raccolta

    func collect(keeping result: CleanupResult? = nil) {
        if let r = Renamer.refusal(forRoot: root), picked == nil { message = r; return }
        phase = .collecting
        message = nil
        lastResult = result
        claudeUsed = false
        let rootURL = root, rec = recursive, only = picked
        Task.detached(priority: .userInitiated) {
            let c = Renamer.collect(root: rootURL, recursive: rec, only: only)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = c.files
                self.skipped = c.skipped
                self.cloudOnly = c.cloudOnly
                self.tooMany = c.tooMany
                self.refreshNames()
                self.phase = .ready
            }
        }
    }

    /// Chiede a iCloud di scaricare i file che sono solo nel cloud, aspetta (fino a 3 minuti) e poi rilegge la cartella.
    func downloadCloud() {
        let urls = cloudOnly
        guard !urls.isEmpty, !downloadingCloud else { return }
        downloadingCloud = true
        message = nil
        Task.detached(priority: .userInitiated) {
            for u in urls { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
            var waited = 0.0
            var left = urls.count
            while waited < 180 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                waited += 2
                // URL nuovi: quelli vecchi ricordano lo stato di prima.
                left = urls.filter { Safety.isCloudOnly(URL(fileURLWithPath: $0.path)) }.count
                if left == 0 { break }
            }
            let stillLeft = left
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.downloadingCloud = false
                self.collect(keeping: self.lastResult)
                if stillLeft > 0 {
                    self.message = "\(stillLeft) file stanno ancora scaricando da iCloud: premi di nuovo «Scarica da iCloud» fra qualche minuto."
                }
            }
        }
    }

    func refreshNames() {
        var f = files
        Renamer.assignNames(&f, style: style)
        withAnimation(.easeInOut(duration: 0.25)) { files = f }
    }

    func setInclude(_ id: Int, _ on: Bool) {
        guard let i = files.firstIndex(where: { $0.id == id }) else { return }
        files[i].include = on
        refreshNames()
    }

    func setDesc(_ id: Int, _ text: String, ente: String, dopo: String) {
        guard let i = files.firstIndex(where: { $0.id == id }) else { return }
        files[i].desc = text
        files[i].ente = ente
        files[i].dopo = dopo
        refreshNames()
    }

    // MARK: Claude in chat

    nonisolated static var inventoryURL: URL { ChatHandoff.folder.appendingPathComponent("inventario-rinomina.json") }
    nonisolated static var proposalURL: URL { ChatHandoff.folder.appendingPathComponent("proposta-rinomina.json") }

    nonisolated static let instructions = """
    ISTRUZIONI PER CLAUDE (rinomina)
    Per ogni file dell'elenco proponi:
    - "descrizione": breve e chiara in italiano, prima il tipo di documento e poi il dettaglio (2-6 parole),
      es. "Bolletta luce", "Fattura 2026-118", "Contratto affitto via Roma", "Referto analisi sangue".
    - "ente": l'azienda, l'ufficio o la persona a cui si riferisce (es. "Enel", "Agenzia delle Entrate", "Mamma"),
      oppure "" se non c'è. Non ripeterlo nella descrizione: l'app lo mette all'inizio tra parentesi quadre.
    - "data": la data del documento (non del file) se l'estratto la mostra, AAAA-MM-GG, altrimenti null.
    - "dopo" (facoltativo): parola messa dopo la data, per tenere vicini documenti collegati dello stesso mese.
      Usa "saldo" per pagamenti, ricevute e bonifici di una bolletta o fattura: «[Enel] Bolletta luce 2024-07 saldo»
      viene subito dopo «[Enel] Bolletta luce 2024-07». In quel caso la descrizione è quella del documento pagato.
    Usa nome, tipo ed estratto. Niente / : [ ]. Se non capisci cos'è, lascia la "propostaLocale".
    L'app compone il nome finale come "[Enel] Bolletta luce 2026-03.pdf" (senza ente: "Bolletta luce 2026-03.pdf").
    Scrivi accanto il file proposta-rinomina.json:
    { "versione": 1, "tipo": "rinomina", "nomi": [ { "percorso": "<percorso esatto dell'elenco>", "descrizione": "Bolletta luce", "ente": "Enel", "data": "2026-03-15", "dopo": "" } ] }
    Non rinominare né spostare file: lo fa l'app dopo l'approvazione.
    """

    struct InvFile: Codable {
        let percorso: String; let nome: String; let tipo: String; let data: String?; let fonteData: String
        let estratto: String?; let propostaLocale: String; let enteLocale: String; let dopoLocale: String
    }
    struct Inventory: Codable {
        let versione: Int; let tipo: String; let cartella: String; let stile: String; let creato: String
        let istruzioni: String; let file: [InvFile]
    }
    struct Proposal: Codable {
        struct Name: Codable { let percorso: String; let descrizione: String?; let ente: String?; let data: String?; let dopo: String? }
        let versione: Int?; let tipo: String?; let nomi: [Name]
    }

    func exportForChat() {
        let snapshot = files, withExcerpt = includeExcerpt, rootPath = root.path, st = style
        progress = "Preparo l'elenco per Claude…"
        Task.detached(priority: .userInitiated) { [weak self] in
            let ex = withExcerpt ? Organizer.excerpts(snapshot.map { ($0.url, $0.ext) }, ocr: true, progress: { d, n in
                Task { @MainActor [weak self] in self?.progress = "Leggo l'inizio dei file: \(d) di \(n)…" }
            }) : []
            let inv = Inventory(versione: 1, tipo: "rinomina", cartella: rootPath, stile: st.rawValue,
                                creato: ISO8601DateFormatter().string(from: Date()), istruzioni: Self.instructions,
                                file: snapshot.enumerated().map { k, f in
                                    InvFile(percorso: f.rel, nome: f.name, tipo: f.kind,
                                            data: f.date.map { Renamer.dayFormat.string(from: $0) }, fonteData: f.dateSource,
                                            estratto: withExcerpt ? ex[k] : nil, propostaLocale: f.desc, enteLocale: f.ente, dopoLocale: f.dopo)
                                })
            var err: String?
            do {
                try FileManager.default.createDirectory(at: ChatHandoff.folder, withIntermediateDirectories: true)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                try enc.encode(inv).write(to: Self.inventoryURL, options: .atomic)
                try? FileManager.default.removeItem(at: Self.proposalURL)
            } catch { err = error.localizedDescription }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = ""
                self.message = err.map { "Non sono riuscito a scrivere l'elenco: \($0)" }
                    ?? "Elenco pronto in PuliziaMac/organizza. Ora scrivi a Claude nella chat del progetto: «Ho esportato l'elenco da rinominare, preparami i nomi». Quando ha finito, clicca «Importa i nomi di Claude»."
            }
        }
    }

    func importFromChat() {
        guard let data = try? Data(contentsOf: Self.proposalURL) else {
            message = "Non trovo ancora i nomi di Claude (proposta-rinomina.json in PuliziaMac/organizza)."; return
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            message = "Il file di Claude non è nel formato giusto: chiedigli di riscriverlo."; return
        }
        func norm(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }
        var byPath: [String: Int] = [:]
        for i in files.indices { byPath[norm(files[i].rel)] = i }
        var applied = 0, unknown = 0
        for n in p.nomi {
            guard let i = byPath[norm(n.percorso)] else { unknown += 1; continue }
            if let d = n.descrizione.map(Renamer.clean), !d.isEmpty { files[i].desc = d }
            if let e = n.ente { files[i].ente = Renamer.clean(e) }
            if let d = n.dopo { files[i].dopo = Renamer.clean(d) }
            if let ds = n.data, let d = Renamer.dayFormat.date(from: ds),
               (1990...(Calendar.current.component(.year, from: Date()) + 1)).contains(Calendar.current.component(.year, from: d)) {
                files[i].date = d
                files[i].dateSource = "da Claude"
            }
            files[i].byClaude = true
            applied += 1
        }
        claudeUsed = applied > 0
        refreshNames()
        message = "Nomi di Claude importati: \(applied) file." + (unknown > 0 ? " \(unknown) ignorati perché non sono nell'elenco." : "")
    }

    // MARK: Rinomina

    func apply(into app: AppModel) {
        let list = toRename
        guard !list.isEmpty else { return }
        phase = .applying
        let opID = UUID()
        Task.detached(priority: .userInitiated) {
            let result = Renamer.apply(list, operationID: opID) { i, name in
                Task { @MainActor [weak self] in self?.progress = "Rinomino \(i + 1) di \(list.count) · \(name)" }
            }
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: result.moved)
                CleanupLog.save(app.log)
                guard let self else { return }
                // Rileggo la cartella: i file appena rinominati restano nell'elenco (con il nome nuovo),
                // così si possono ancora esportare per Claude o correggere.
                let renamed = Dictionary(result.moved.map { ($0.originalPath, $0.trashPath) }, uniquingKeysWith: { a, _ in a })
                if let p = self.picked {
                    self.picked = p.map { u in renamed[u.path].map { URL(fileURLWithPath: $0) } ?? u }
                }
                self.progress = ""
                self.collect(keeping: result)
            }
        }
    }
}
