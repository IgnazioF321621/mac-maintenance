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
    /// Cartelle (1.8.0): le sottocartelle e, se scelta da te, la cartella stessa. Il nome nuovo lo propone Claude o lo scrivi tu.
    @Published var folders: [RenFolder] = []

    struct RenFolder: Identifiable {
        let id: Int
        let url: URL
        /// Percorso relativo alla cartella scelta ("" = la cartella stessa).
        let rel: String
        var newName: String
        var include = true
        var motivo: String?
        var name: String { url.lastPathComponent }
        var changed: Bool { !newName.isEmpty && newName != name }
    }
    var foldersToRename: [RenFolder] { folders.filter { $0.include && $0.changed } }
    var renameCount: Int { toRename.count + foldersToRename.count }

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
        use(panel.urls.map { $0.standardizedFileURL })
    }

    /// Cartella o file scelti (dal pannello o trascinati dal Finder).
    func use(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        if urls.count == 1, FileDrop.isFolder(urls[0]) {
            if let r = Renamer.refusal(forRoot: urls[0]) { message = r; return }
            picked = nil
            source = .custom(urls[0])
        } else {
            let files = FileDrop.split(urls).files
            guard !files.isEmpty else { message = "Scegli una sola cartella, oppure dei file."; return }
            picked = files
            source = .custom(FileDrop.commonParent(files) ?? files[0].deletingLastPathComponent())
        }
        reset()
        collect()
    }

    func reset() {
        zipsSkipped = false
        files = []; folders = []; phase = .idle; lastResult = nil; message = nil; claudeUsed = false
    }

    // MARK: Raccolta

    func collect(keeping result: CleanupResult? = nil) {
        if let r = Renamer.refusal(forRoot: root), picked == nil { message = r; return }
        phase = .collecting
        message = nil
        lastResult = result
        claudeUsed = false
        let rootURL = root, rec = recursive, only = picked
        var isCustom = false
        if case .custom = source { isCustom = true }
        let withRoot = isCustom
        Task.detached(priority: .userInitiated) {
            let c = Renamer.collect(root: rootURL, recursive: rec, only: only)
            // Cartelle: solo quando si lavora su una cartella (non su file scelti uno per uno).
            var dirs: [RenFolder] = []
            if only == nil {
                if withRoot { dirs.append(RenFolder(id: 0, url: rootURL, rel: "", newName: rootURL.lastPathComponent)) }
                for (u, rel) in Renamer.collectFolders(root: rootURL, recursive: rec) {
                    dirs.append(RenFolder(id: dirs.count, url: u, rel: rel, newName: u.lastPathComponent))
                }
            }
            let folderList = dirs
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.folders = folderList
                self.files = c.files
                self.skipped = c.skipped
                self.cloudOnly = c.cloudOnly
                self.tooMany = c.tooMany
                self.refreshNames()
                self.phase = .ready
            }
        }
    }

    // MARK: Zip trovati (1.8.1)

    @Published var zipsSkipped = false
    var zipsFound: [URL] { zipsSkipped || phase != .ready ? [] : ZipTool.zips(in: files.map(\.url)) }

    /// Apre gli zip trovati e rilegge la cartella con le sottocartelle (dove ora c'è il contenuto).
    func openZips(into app: AppModel) {
        let zips = zipsFound
        guard !zips.isEmpty, !busy else { return }
        phase = .collecting
        progress = "Apro gli zip…"
        let opID = UUID()
        Task.detached(priority: .userInitiated) {
            let r = ZipTool.open(zips, operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    // Un avanzamento arrivato in ritardo, a lavoro finito, non deve lasciare la scritta (e i pulsanti bloccati).
                    if self?.progress.isEmpty == false { self?.progress = "Apro \(i + 1) di \(zips.count) · \(name)" }
                }
            }
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: r.log)
                CleanupLog.save(app.log)
                guard let self else { return }
                self.progress = ""
                if self.picked == nil && !r.opened.isEmpty { self.recursive = true }
                // File scelti uno per uno: gli zip aperti escono dall'elenco, entrano i file che contenevano.
                if let p = self.picked {
                    var list = p.filter { u in !r.opened.contains { $0.zip == u } }
                    for o in r.opened {
                        let inside = (FileManager.default.enumerator(at: o.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
                            .compactMap { $0 as? URL } ?? []).filter { !FileDrop.isFolder($0) }
                        list += inside
                    }
                    self.picked = list
                }
                self.collect(keeping: self.lastResult)
                self.message = ZipTool.summary(r)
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
    CARTELLE (facoltativo): "cartelle" elenca le sottocartelle (percorso "" = la cartella scelta stessa).
    Se un nome di cartella è sbagliato, poco chiaro o non segue lo stile delle altre, aggiungi alla proposta
    "cartelle": [ { "percorso": "<percorso esatto della cartella>", "nome": "Nuovo nome", "motivo": "perché" } ].
    Solo il nome cambia, la cartella resta dov'è. Non elencare quelle che vanno già bene. Niente / : nei nomi.
    Non rinominare né spostare file: lo fa l'app dopo l'approvazione.
    """

    struct InvFile: Codable {
        let percorso: String; let nome: String; let tipo: String; let data: String?; let fonteData: String
        let estratto: String?; let propostaLocale: String; let enteLocale: String; let dopoLocale: String
    }
    struct InvFolder: Codable { let percorso: String; let nome: String; let file: Int }
    struct Inventory: Codable {
        let versione: Int; let tipo: String; let cartella: String; let stile: String; let creato: String
        let istruzioni: String; let file: [InvFile]
        var cartelle: [InvFolder]? = nil
    }
    struct Proposal: Codable {
        struct Name: Codable { let percorso: String; let descrizione: String?; let ente: String?; let data: String?; let dopo: String? }
        struct Folder: Codable { let percorso: String; let nome: String; let motivo: String? }
        let versione: Int?; let tipo: String?; let nomi: [Name]?
        let cartelle: [Folder]?
    }

    func exportForChat() {
        let snapshot = files, withExcerpt = includeExcerpt, rootPath = root.path, st = style
        let folderSnap = folders.map { f in
            InvFolder(percorso: f.rel, nome: f.name,
                      file: files.filter { $0.url.standardizedFileURL.path.hasPrefix(f.url.standardizedFileURL.path + "/") }.count)
        }
        progress = "Preparo l'elenco per Claude…"
        Task.detached(priority: .userInitiated) { [weak self] in
            let ex = withExcerpt ? Organizer.excerpts(snapshot.map { ($0.url, $0.ext) }, ocr: true, progress: { d, n in
                Task { @MainActor [weak self] in
                    // Un avanzamento arrivato in ritardo, a lavoro finito, non deve lasciare la scritta (e i pulsanti bloccati).
                    if self?.progress.isEmpty == false { self?.progress = "Leggo l'inizio dei file: \(d) di \(n)…" }
                }
            }) : []
            var inv = Inventory(versione: 1, tipo: "rinomina", cartella: rootPath, stile: st.rawValue,
                                creato: ISO8601DateFormatter().string(from: Date()), istruzioni: Self.instructions,
                                file: snapshot.enumerated().map { k, f in
                                    InvFile(percorso: f.rel, nome: f.name, tipo: f.kind,
                                            data: f.date.map { Renamer.dayFormat.string(from: $0) }, fonteData: f.dateSource,
                                            estratto: withExcerpt ? ex[k] : nil, propostaLocale: f.desc, enteLocale: f.ente, dopoLocale: f.dopo)
                                })
            if !folderSnap.isEmpty { inv.cartelle = folderSnap }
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
        var byFolder: [String: Int] = [:]
        for i in folders.indices { byFolder[norm(folders[i].rel)] = i }
        var foldersApplied = 0
        for c in p.cartelle ?? [] {
            guard let i = byFolder[norm(c.percorso)] else { unknown += 1; continue }
            let n = Renamer.cleanFolder(c.nome)
            guard !n.isEmpty else { continue }
            folders[i].newName = n
            folders[i].motivo = c.motivo
            folders[i].include = true
            foldersApplied += 1
        }
        for n in p.nomi ?? [] {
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
        claudeUsed = applied > 0 || foldersApplied > 0
        refreshNames()
        message = "Nomi di Claude importati: \(applied) file" + (foldersApplied > 0 ? " e \(foldersApplied) cartell\(foldersApplied == 1 ? "a" : "e")." : ".") + (unknown > 0 ? " \(unknown) ignorati perché non sono nell'elenco." : "")
    }

    // MARK: Rinomina

    func apply(into app: AppModel) {
        let list = toRename
        let dirList = foldersToRename.map { (url: $0.url, newName: $0.newName) }
        guard !list.isEmpty || !dirList.isEmpty else { return }
        phase = .applying
        let opID = UUID()
        let oldRoot = root
        Task.detached(priority: .userInitiated) {
            // Prima i file (i percorsi sono quelli di adesso), poi le cartelle dalla più profonda.
            let fileResult = list.isEmpty ? CleanupResult() : Renamer.apply(list, operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    // Un avanzamento arrivato in ritardo, a lavoro finito, non deve lasciare la scritta (e i pulsanti bloccati).
                    if self?.progress.isEmpty == false { self?.progress = "Rinomino \(i + 1) di \(list.count) · \(name)" }
                }
            }
            let dirResult = dirList.isEmpty ? CleanupResult() : Renamer.applyFolders(dirList, operationID: opID)
            var both = fileResult
            both.moved += dirResult.moved
            both.failed += dirResult.failed
            let result = both
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: fileResult.moved)
                CleanupLog.save(app.log)
                app.appendFolderRenames(dirResult.moved)
                guard let self else { return }
                // La cartella scelta ha cambiato nome: si continua a lavorare su quella nuova.
                if let e = dirResult.moved.first(where: { $0.originalPath == oldRoot.path }) {
                    self.source = .custom(URL(fileURLWithPath: e.trashPath, isDirectory: true))
                }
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
