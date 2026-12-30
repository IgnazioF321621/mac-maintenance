import Foundation
import SwiftUI
import AppKit

@MainActor
final class RenameModel: ObservableObject {
    enum Phase { case idle, collecting, ready, applying }
    enum Source: Hashable { case folder(OrgFolder), custom(URL) }

    @Published var source: Source = .folder(.downloads)
    @Published var recursive = false
    @Published var style: NameStyle = .of(.rename) { didSet { refreshNames() } }
    @Published var files: [RenFile] = []
    @Published var phase: Phase = .idle
    @Published var skipped = 0
    /// File che sono solo in iCloud: si possono scaricare e poi rinominare.
    @Published var cloudOnly: [URL] = []
    @Published var downloadingCloud = false
    var skippedCloud: Int { cloudOnly.count }
    /// File modificati nell'ultimo minuto, lasciati fuori (1.10.3): si possono includere con «Includi comunque».
    @Published var recentFiles: [URL] = []
    /// «Includi comunque» premuto: per questa cartella i file recenti entrano nell'elenco.
    @Published var includeRecent = false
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
        if let picked { return picked.count == 1 ? picked[0].lastPathComponent : "\(Fmt.number(picked.count)) file scelti" }
        switch source {
        case .folder(let f): return f.rawValue
        case .custom(let u): return u.lastPathComponent
        }
    }
    var toRename: [RenFile] { files.filter { $0.include && !$0.unchanged } }
    var alreadyOK: Int { files.filter { $0.unchanged }.count }
    var busy: Bool { phase == .collecting || phase == .applying || downloadingCloud }

    /// Che cosa sta facendo l'app adesso, da mostrare accanto ai pulsanti grigi (1.10.4). nil = niente.
    var activity: String? {
        if downloadingCloud { return nil }   // ha già la sua riga nel passo 1
        if !progress.isEmpty { return progress }
        switch phase {
        case .applying: return "Rinomino i file…"
        case .collecting: return "Leggo la cartella…"
        default: return nil
        }
    }

    // MARK: Proposta già pronta (1.10.4)

    /// Copia di riserva dei nomi di Claude, fatta quando si esporta di nuovo (prima venivano cancellati).
    nonisolated static var previousProposalURL: URL { ChatHandoff.folder.appendingPathComponent("proposta-rinomina-precedente.json") }
    /// Chiede conferma prima di esportare di nuovo quando ci sono nomi di Claude non ancora caricati.
    @Published var confirmReexport = false
    var previousProposalExists: Bool { FileManager.default.fileExists(atPath: Self.previousProposalURL.path) }

    /// «Chiedi a Claude»: se ci sono già nomi pronti non caricati, prima chiede.
    func askClaude() {
        if proposalExists && !claudeUsed { confirmReexport = true } else { exportForChat() }
    }

    /// Rimette i nomi di Claude messi da parte e li carica.
    func importPrevious() {
        let fm = FileManager.default
        guard previousProposalExists else { return }
        try? fm.removeItem(at: Self.proposalURL)
        try? fm.moveItem(at: Self.previousProposalURL, to: Self.proposalURL)
        importFromChat()
    }

    // MARK: Passi come in Organizza (1.10)

    /// «Chiedi a Claude» premuto: ora si mostra la frase da copiare in chat.
    @Published var exported = false
    /// La proposta caricata era per un'altra cartella: quale.
    @Published var wrongFolder: URL?
    /// Riepilogo dell'ultima rinomina.
    @Published var summary: WorkSummary?
    /// Avviso sul download da iCloud.
    @Published var cloudNote: String?
    /// Carica i nomi di Claude appena la cartella è pronta (dopo «Apri quella cartella»).
    private var importWhenReady = false

    /// La frase da scrivere a Claude nella chat del progetto.
    var chatPhrase: String {
        "Ho esportato l'elenco da rinominare di «\(sourceLabel)», preparami i nomi"
    }
    /// Claude ha già scritto dei nomi (dopo l'ultimo «Chiedi a Claude»)?
    var proposalExists: Bool { FileManager.default.fileExists(atPath: Self.proposalURL.path) }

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
            // Solo sottocartelle (tipico di un disco esterno): si guarda anche lì dentro.
            if FolderReader.onlySubfolders(urls[0]) { recursive = true }
        } else {
            let files = FileDrop.split(urls).files
            guard !files.isEmpty else { message = "Scegli una sola cartella, oppure dei file."; return }
            if let why = files.lazy.compactMap({ ExternalDisk.refusal($0) }).first { message = why; return }
            picked = files
            source = .custom(FileDrop.commonParent(files) ?? files[0].deletingLastPathComponent())
        }
        reset()
        collect()
    }

    func reset() {
        zipsSkipped = false
        files = []; folders = []; phase = .idle; lastResult = nil; message = nil; claudeUsed = false
        exported = false; wrongFolder = nil; summary = nil; cloudNote = nil; cloudOnly = []
        recentFiles = []; includeRecent = false
    }

    // MARK: Raccolta

    func collect(keeping result: CleanupResult? = nil, fetchCloud: Bool = true) {
        if let r = Renamer.refusal(forRoot: root), picked == nil {
            message = r
            // Mai lasciare l'app «occupata» per sempre (pulsanti grigi, icona che pulsa): 1.10.4.
            if phase == .collecting || phase == .applying { phase = files.isEmpty ? .idle : .ready }
            return
        }
        phase = .collecting
        message = nil
        lastResult = result
        claudeUsed = false
        exported = false
        wrongFolder = nil
        if fetchCloud { cloudNote = nil }
        let rootURL = root, rec = recursive, only = picked, withRecent = includeRecent, style = style
        var isCustom = false
        if case .custom = source { isCustom = true }
        let withRoot = isCustom
        Task.detached(priority: .userInitiated) {
            var c = Renamer.collect(root: rootURL, recursive: rec, only: only, includeRecent: withRecent, style: style)
            LocalNaming.improve(&c.files, style: style) { done, n in
                Task { @MainActor [weak self] in
                    if self?.phase == .collecting { self?.progress = "Leggo i documenti: \(done) di \(n)…" }
                }
            }
            let collected = c
            // Cartelle: solo quando si lavora su una cartella (non su file scelti uno per uno).
            var dirs: [RenFolder] = []
            if only == nil {
                // Il disco intero non si rinomina: solo le cartelle che contiene.
                if withRoot && !ExternalDisk.isVolumeRoot(rootURL) { dirs.append(RenameModel.folderEntry(id: 0, url: rootURL, rel: "")) }
                for (u, rel) in Renamer.collectFolders(root: rootURL, recursive: rec) {
                    dirs.append(RenameModel.folderEntry(id: dirs.count, url: u, rel: rel))
                }
            }
            let folderList = dirs
            await MainActor.run { [weak self] in
                guard let self else { return }
                // Maiuscole (con il dizionario del Mac per riconoscere i nomi propri): sul thread principale.
                self.folders = RenameModel.caseFixed(folderList, files: collected.files)
                self.files = collected.files
                ReadIssues.shared.publish()
                self.skipped = collected.skipped
                self.cloudOnly = collected.cloudOnly
                self.recentFiles = collected.recent
                self.tooMany = collected.tooMany
                self.refreshNames()
                self.phase = .ready
                self.progress = ""
                if fetchCloud && !collected.cloudOnly.isEmpty {
                    // File solo su iCloud: li scarico io e rileggo, così entrano nell'elenco (1.10).
                    self.downloadCloud()
                } else if self.importWhenReady {
                    self.importWhenReady = false
                    self.importFromChat()
                }
            }
        }
    }

    /// «Includi comunque»: rilegge la cartella prendendo anche i file appena modificati.
    func includeRecentFiles() {
        guard !busy, !recentFiles.isEmpty else { return }
        includeRecent = true
        collect(keeping: lastResult, fetchCloud: false)
    }

    /// Una cartella dell'elenco. Regola automatica (1.10): le maiuscole del formato scelto («Bollette Luce» → «Bollette luce»),
    /// tranne cartelle numerate, sigle, marchi e cartelle dentro «Collaboratori», «Fornitori»… (nomi di persone).
    nonisolated static func folderEntry(id: Int, url: URL, rel: String) -> RenFolder {
        RenFolder(id: id, url: url, rel: rel, newName: url.lastPathComponent)
    }

    private static func caseFixed(_ list: [RenFolder], files: [RenFile]) -> [RenFolder] {
        let check = WordCheck.checker, style = NamingPrefs.shared.names(.rename).cartelle
        // Gli enti dei file (es. «[Brian Tracy] Goals!») sono nomi propri: nelle cartelle restano maiuscoli.
        let enti = Set(files.map(\.ente).filter { !$0.isEmpty }.flatMap { $0.components(separatedBy: " ") })
        return list.map { caseFixed($0, style: style, isCommon: check, keep: enti) }
    }

    /// È cambiato il formato delle cartelle: si rifanno le proposte automatiche, non quelle di Claude o scritte a mano.
    func refreshFolders() {
        let auto = Set(FolderStyle.allCases.map(\.label))
        let fresh = Self.caseFixed(folders.map { Self.folderEntry(id: $0.id, url: $0.url, rel: $0.rel) }, files: files)
        for i in folders.indices where folders[i].motivo.map({ auto.contains($0) }) ?? !folders[i].changed {
            var f = fresh[i]
            f.include = folders[i].include
            folders[i] = f
        }
    }

    static func caseFixed(_ entry: RenFolder, style: FolderStyle, isCommon: ((String) -> Bool)?, keep: Set<String> = []) -> RenFolder {
        var f = entry
        let name = f.name
        let parent = f.url.deletingLastPathComponent().lastPathComponent
        guard !Organizer.peopleParents.contains(OrgRules.fold(parent)) else { return f }
        let fixed = Renamer.cleanFolder(style.apply(name, keep: keep, isCommon: isCommon))
        if !fixed.isEmpty && fixed != name {
            f.newName = fixed
            f.motivo = style.label
        }
        return f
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
        progress = "Scarico da iCloud \(Fmt.number(urls.count)) file…"
        Task.detached(priority: .userInitiated) {
            let o = await CloudFetch.download(urls) { done, n in
                Task { @MainActor [weak self] in
                    if self?.downloadingCloud == true { self?.progress = "Scarico da iCloud: \(done) di \(n) file…" }
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.downloadingCloud = false
                self.progress = ""
                let note = CloudFetch.leftText(o)
                self.cloudNote = (o.fetched.isEmpty ? "" : (o.fetched.count == 1 ? "1 file era solo su iCloud: l'ho scaricato. " : "\(Fmt.number(o.fetched.count)) file erano solo su iCloud: li ho scaricati. "))
                    + (note ?? "")
                if self.cloudNote?.isEmpty == true { self.cloudNote = nil }
                self.collect(keeping: self.lastResult, fetchCloud: false)
            }
        }
    }

    func refreshNames() {
        var f = files
        Renamer.assignNames(&f, style: style)
        files = f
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
        files[i].edited = true
        files[i].remembered = false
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
      "" = nome senza data (per libri e simili, dove la data del file è solo quella del download).
    - "dopo" (facoltativo): parola messa in fondo, per tenere vicini documenti collegati dello stesso mese.
      Usa "Saldo" per pagamenti, ricevute e bonifici di una bolletta o fattura e "Fattura" per il documento:
      «[Enel] 2024-07 Luce Fattura» e subito dopo «[Enel] 2024-07 Luce Saldo».
    Usa nome, tipo ed estratto. Niente / : [ ]. Se non capisci cos'è, lascia la "propostaLocale".
    L'app compone il nome finale come "[Enel] 2026-03 Bolletta luce.pdf": ente, poi data, poi descrizione
    (senza ente: "2026-03 Bolletta luce.pdf"; senza data: "[Enel] Bolletta luce.pdf").
    Scrivi accanto il file proposta-rinomina.json:
    { "versione": 1, "tipo": "rinomina", "cartella": "<la "cartella" dell'elenco, copiata uguale>",
      "nomi": [ { "percorso": "<percorso esatto dell'elenco>", "descrizione": "Bolletta luce", "ente": "Enel", "data": "2026-03-15", "dopo": "" } ] }
    "cartella" serve all'app per accorgersi se i nomi sono per un'altra cartella: scrivila sempre.
    CARTELLE (facoltativo): "cartelle" elenca le sottocartelle (percorso "" = la cartella scelta stessa).
    Se un nome di cartella è sbagliato, poco chiaro o non segue lo stile delle altre, aggiungi alla proposta
    "cartelle": [ { "percorso": "<percorso esatto della cartella>", "nome": "Nuovo nome", "motivo": "perché" } ].
    Solo il nome cambia, la cartella resta dov'è. Non elencare quelle che vanno già bene. Niente / : nei nomi.
    Nomi di cartella con solo l'iniziale maiuscola («Bollette luce»); sigle e marchi come sono (FIN, XS, eSpring);
    cartelle numerate («3. BUSINESS») e nomi di persone non si toccano. L'app propone già da sola l'iniziale maiuscola.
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
        /// 1.10: il percorso della cartella dell'elenco (per accorgersi di una proposta per un'altra cartella).
        var cartella: String? = nil
    }
    /// Solo la cartella dell'elenco esportato.
    struct InventoryHeader: Codable { let cartella: String }

    /// La cartella per cui Claude ha scritto i nomi, se NON è quella aperta ora (1.10).
    func proposalFolder(_ p: Proposal) -> URL? {
        guard picked == nil else { return nil }
        func std(_ s: String) -> String { URL(fileURLWithPath: s).standardizedFileURL.path.precomposedStringWithCanonicalMapping }
        let here = std(root.path)
        let fm = FileManager.default
        var explicit = false
        var candidate: String?
        if let c = p.cartella, c.hasPrefix("/") { candidate = c; explicit = true }
        if candidate == nil, let d = try? Data(contentsOf: Self.inventoryURL),
           let h = try? JSONDecoder().decode(InventoryHeader.self, from: d) { candidate = h.cartella }
        guard let c = candidate else { return nil }
        let there = std(c)
        var isDir: ObjCBool = false
        guard there != here, fm.fileExists(atPath: there, isDirectory: &isDir), isDir.boolValue else { return nil }
        if !explicit {
            let names = (p.nomi ?? []).prefix(60).map(\.percorso)
            let inThere = names.filter { fm.fileExists(atPath: there + "/" + $0) }.count
            let inHere = names.filter { fm.fileExists(atPath: here + "/" + $0) }.count
            guard inThere > inHere else { return nil }
        }
        return URL(fileURLWithPath: there, isDirectory: true)
    }

    /// Apre la cartella giusta e carica lì i nomi di Claude.
    func openWrongFolder() {
        guard let url = wrongFolder, !busy else { return }
        let subs = ((try? Data(contentsOf: Self.proposalURL)).flatMap { try? JSONDecoder().decode(Proposal.self, from: $0) }?.nomi ?? [])
            .contains { $0.percorso.contains("/") }
        wrongFolder = nil
        picked = nil
        source = .custom(url)
        if subs { recursive = true }
        reset()
        importWhenReady = true
        collect()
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
            var inv = Inventory(versione: 1, tipo: "rinomina", cartella: rootPath, stile: st.pattern,
                                creato: ISO8601DateFormatter().string(from: Date()), istruzioni: Self.instructions + NamingPrefs.shared.names(.rename).cartelle.chatNote,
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
                // I nomi di Claude già pronti non si cancellano più: vanno da parte (si recuperano con «Recupera»).
                let fm = FileManager.default
                if fm.fileExists(atPath: Self.proposalURL.path) {
                    try? fm.removeItem(at: Self.previousProposalURL)
                    try? fm.moveItem(at: Self.proposalURL, to: Self.previousProposalURL)
                }
            } catch { err = error.localizedDescription }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = ""
                self.message = err.map { "Non sono riuscito a scrivere l'elenco: \($0)" }
                self.exported = err == nil
            }
        }
    }

    func importFromChat() {
        guard let data = try? Data(contentsOf: Self.proposalURL) else {
            message = "Non trovo ancora i nomi di Claude (proposta-rinomina.json in PuliziaMac/organizza)."
                + (previousProposalExists ? " Ci sono però i nomi che Claude aveva preparato prima: puoi recuperarli con «Recupera i nomi precedenti»." : "")
            return
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            message = "Il file di Claude non è nel formato giusto: chiedigli di riscriverlo."; return
        }
        wrongFolder = nil
        if let other = proposalFolder(p) {
            // I nomi sono per un'altra cartella (magari con lo stesso nome): non li applico qui.
            wrongFolder = other
            message = nil
            return
        }
        func norm(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }
        // Lavoro su copie e le rimetto una volta sola: modificare `files` (pubblicato) file per file
        // ridisegnava l'elenco a ogni campo e con 1500 libri l'app restava bloccata (Ignazio, 2026-12-20).
        var files = self.files
        var folders = self.folders
        var byPath: [String: Int] = [:]
        for i in files.indices { byPath[norm(files[i].rel)] = i }
        var applied = 0, unknown = 0
        var unknownNames: [String] = []
        var byFolder: [String: Int] = [:]
        for i in folders.indices { byFolder[norm(folders[i].rel)] = i }
        var foldersApplied = 0
        for c in p.cartelle ?? [] {
            guard let i = byFolder[norm(c.percorso)] else { unknown += 1; unknownNames.append(c.percorso); continue }
            let n = Renamer.cleanFolder(c.nome)
            guard !n.isEmpty else { continue }
            folders[i].newName = n
            folders[i].motivo = c.motivo
            folders[i].include = true
            foldersApplied += 1
        }
        for n in p.nomi ?? [] {
            guard let i = byPath[norm(n.percorso)] else { unknown += 1; unknownNames.append(n.percorso); continue }
            if let d = n.descrizione.map(Renamer.clean), !d.isEmpty { files[i].desc = d }
            if let e = n.ente { files[i].ente = Renamer.clean(e) }
            if let d = n.dopo { files[i].dopo = Renamer.clean(d) }
            if Renamer.wantsNoDate(n.data) {
                files[i].date = nil
                files[i].dateSource = "tolta da Claude"
            } else if let ds = n.data, let d = Renamer.dayFormat.date(from: ds),
               (1990...(Calendar.current.component(.year, from: Date()) + 1)).contains(Calendar.current.component(.year, from: d)) {
                files[i].date = d
                files[i].dateSource = "da Claude"
                files[i].precisione = nil
            }
            files[i].byClaude = true
            files[i].edited = false
            files[i].remembered = false
            applied += 1
        }
        self.files = files
        self.folders = folders
        claudeUsed = applied > 0 || foldersApplied > 0
        exported = false
        lastUnknown = unknownNames
        refreshNames()
        message = "Nomi di Claude importati: \(applied) file" + (foldersApplied > 0 ? " e \(foldersApplied) cartell\(foldersApplied == 1 ? "a" : "e")." : ".") + (unknown > 0 ? " \(unknown) ignorati perché non sono nell'elenco." : "")
    }

    /// Nomi della proposta di Claude che non erano nell'elenco (per il riepilogo).
    private var lastUnknown: [String] = []

    // MARK: Rinomina

    func apply(into app: AppModel) {
        let list = toRename
        let unchecked = files.filter { !$0.include && !$0.unchanged }.map(\.name)
        let uncheckedDirs = folders.filter { !$0.include && $0.changed }.map(\.name)
        let okAlready = alreadyOK
        let unknown = lastUnknown
        let cloudLeft = cloudOnly
        let skippedN = skipped
        let recentLeft = recentFiles
        let dirList = foldersToRename.map { (url: $0.url, newName: $0.newName) }
        guard !list.isEmpty || !dirList.isEmpty else { return }
        phase = .applying
        // Subito una scritta: con molti file (o in iCloud) la rinomina può durare, e senza sembrava bloccata.
        progress = "Rinomino \(Fmt.number(list.count)) file" + (dirList.isEmpty ? "" : " e \(dirList.count) cartelle") + "…"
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
                // Un solo salvataggio del registro (con migliaia di righe ogni salvataggio pesa).
                if dirResult.moved.isEmpty { CleanupLog.save(app.log) } else { app.appendFolderRenames(dirResult.moved) }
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
                // Le correzioni fatte con la matita si ricordano solo a rinomina riuscita.
                let done = Set(fileResult.moved.map(\.originalPath))
                NamingPrefs.shared.learn(list.filter { done.contains($0.url.path) }.map {
                    .init(localDesc: $0.localDesc, localEnte: $0.localEnte, desc: $0.desc, ente: $0.ente, corrected: $0.edited)
                })
                // Riepilogo (1.10): rinominati, saltati e perché.
                let fileN = fileResult.moved.count, dirN = dirResult.moved.count
                var sum = WorkSummary(title: "Riepilogo: \(fileN) file" + (dirN > 0 ? " e \(dirN) cartell\(dirN == 1 ? "a" : "e")" : "") + " rinominati")
                sum.lines.append(.init(icon: "checkmark.circle.fill", ok: true,
                                       text: "\(fileN) file con il nome nuovo" + (dirN > 0 ? ", \(dirN) cartell\(dirN == 1 ? "a" : "e") rinominat\(dirN == 1 ? "a" : "e")." : ".")))
                if okAlready > 0 { sum.lines.append(.init(icon: "checkmark.circle", ok: true, text: "\(okAlready) avevano già il nome giusto.")) }
                sum.lines += WorkSummary.failures(result.failed).map {
                    WorkSummary.Line(icon: $0.icon, ok: false, text: $0.text.replacingOccurrences(of: "non spostati", with: "non rinominati"), files: $0.files)
                }
                if !unchecked.isEmpty || !uncheckedDirs.isEmpty {
                    sum.lines.append(.init(icon: "square", ok: false, text: "\(unchecked.count + uncheckedDirs.count) lasciati com'erano: hai tolto tu la spunta.",
                                           files: unchecked + uncheckedDirs))
                }
                let stillCloud = cloudLeft.filter { CloudFetch.stillCloud($0) }
                if !stillCloud.isEmpty {
                    sum.lines.append(.init(icon: "icloud", ok: false, text: "\(stillCloud.count) non rinominati: sono ancora solo su iCloud.",
                                           files: stillCloud.map(\.lastPathComponent)))
                }
                if !recentLeft.isEmpty {
                    sum.lines.append(.init(icon: "clock", ok: false, text: "\(recentLeft.count) lasciati fuori perché modificati nell'ultimo minuto (forse ancora in download o aperti).",
                                           files: recentLeft.map(\.lastPathComponent)))
                }
                if skippedN > 0 {
                    sum.lines.append(.init(icon: "lock", ok: false, text: "\(skippedN) mai toccati: file di sistema, in uso, di programmi o progetti, o di tipo sconosciuto."))
                }
                if !unknown.isEmpty {
                    sum.lines.append(.init(icon: "questionmark.circle", ok: false,
                                           text: "\(unknown.count) nomi della proposta di Claude non erano nell'elenco (forse già rinominati).", files: unknown))
                }
                self.lastUnknown = []
                self.collect(keeping: result)
                self.summary = sum
            }
        }
    }
}
