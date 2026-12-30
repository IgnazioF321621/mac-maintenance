import Foundation
import SwiftUI
import AppKit

@MainActor
final class OrganizerModel: ObservableObject {
    enum Phase { case idle, collecting, ready, asking, applying }

    @Published var folder: OrgFolder = .all
    /// Cartella scelta da te (al posto di Download, Scrivania, Documenti o Tutte).
    @Published var custom: URL?
    /// Cartella scelta: true = le cartelle per argomento si creano dentro di lei; false = nell'archivio Documenti.
    @Published var customInside = true
    /// Cartella scelta: anche i file nelle sottocartelle.
    @Published var customRecursive = false
    /// File trascinati: si riordinano solo questi (percorsi). nil = tutta la cartella.
    @Published var onlyFiles: Set<String>?
    /// File arrivati negli ultimi giorni lasciati in Download e Scrivania (0 = nessuno).
    @Published var recentDays: Int = UserDefaults.standard.object(forKey: "organizza.giorniRecenti") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(recentDays, forKey: "organizza.giorniRecenti") }
    }
    /// Cartelle profonde: le sottocartelle sotto mini (anni, mesi…) restano com'erano quando il file cambia argomento.
    @Published var keepSubfolders: Bool = UserDefaults.standard.object(forKey: "organizza.sottocartelle") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepSubfolders, forKey: "organizza.sottocartelle") }
    }
    /// Riordino + Rinomina insieme.
    @Published var alsoRename: Bool = UserDefaults.standard.bool(forKey: "organizza.rinomina") {
        didSet {
            UserDefaults.standard.set(alsoRename, forKey: "organizza.rinomina")
            if alsoRename != oldValue { alsoRenameChanged() }
        }
    }
    /// Le tue regole (salvate sul Mac).
    @Published var rules: [OrgRule] = OrgRules.load()
    /// Cartelle nuove create dall'anteprima: esistono solo quando ci finisce un file.
    @Published var extraTopics: [String: [String]] = [:]
    /// Cartelle già presenti nella destinazione (lette all'inizio).
    @Published var diskTopics: [String: [String]] = [:]
    /// File selezionati nell'anteprima (per spostarli insieme).
    @Published var selection = Set<Int>()
    @Published var naming = false

    @Published var files: [OrgFile] = []
    @Published var phase: Phase = .idle
    @Published var skippedCloud = 0
    /// File solo su iCloud trovati nella cartella: si scaricano da soli (1.10).
    @Published var cloudURLs: [URL] = []
    @Published var fetchingCloud = false
    @Published var skippedOther = 0
    @Published var skippedRecent = 0
    @Published var tooMany = false
    @Published var includeExcerpt = true
    @Published var hasKey = KeychainStore.load() != nil
    @Published var progress = ""
    @Published var message: String?
    @Published var lastResult: CleanupResult?
    @Published var spent: Double = 0
    @Published var claudeUsed = false
    @Published var showApplyConfirm = false
    @Published var exportedURL: URL?
    /// Gruppi di file simili (solo archivio unico): si sceglie quale tenere, gli altri vanno nel Cestino.
    @Published var similar: [SimilarGroup] = []
    /// Cartelle già esistenti in Download e Scrivania (solo archivio unico).
    @Published var dirs: [OrgDir] = []

    var unified: Bool { folder == .all && custom == nil }
    /// La cartella da cui partono i file.
    var root: URL { custom ?? folder.url }
    /// La cartella in cui nascono le cartelle per argomento.
    var destRoot: URL {
        // Un disco esterno si riordina sempre al suo interno: i file non passano sul Mac.
        if let custom { return customInside || onExternalDisk ? custom : Archive.destination }
        return unified ? Archive.destination : folder.url
    }
    var onExternalDisk: Bool { custom.map { ExternalDisk.isExternal($0.path) } ?? false }
    var sourceName: String { custom?.lastPathComponent ?? folder.rawValue }
    var destName: String {
        destRoot.standardizedFileURL.path == Archive.destination.standardizedFileURL.path ? "Documenti" : destRoot.lastPathComponent
    }
    var target: HandoffTarget {
        if let custom { return .custom(custom, destination: destRoot) }
        return .preset(folder)
    }
    /// Le regole valgono quando la destinazione è l'archivio Documenti.
    var rulesActive: Bool { destRoot.standardizedFileURL.path == Archive.destination.standardizedFileURL.path }
    /// Le cartelle in arrivo da Download e Scrivania: lì valgono i «file recenti».
    var usesRecent: Bool {
        if custom != nil { return false }
        return folder != .documents
    }

    /// File che andranno nel Cestino perché in un gruppo di simili è stato scelto un altro file.
    var discardedIDs: Set<Int> {
        var out = Set<Int>()
        let inWhole = Set(files.filter { wholeDir($0) != nil }.map { $0.id })
        for g in similar { if let k = g.keep { out.formUnion(g.members.filter { $0 != k && !inWhole.contains($0) }) } }
        return out
    }
    func wholeDir(_ f: OrgFile) -> OrgDir? {
        guard let id = f.dirID, let d = dirs.first(where: { $0.id == id }), d.mode == .whole else { return nil }
        return d
    }
    /// Il file come verrà spostato: se la sua cartella si sposta intera prende argomento della cartella e sottocartelle.
    func effective(_ f: OrgFile) -> OrgFile {
        Archive.effective(f, dirs: dirs)
    }
    /// La cartella in cui finirà il file.
    func destinationDir(_ f: OrgFile) -> URL {
        unified ? Archive.destinationDir(f) : Organizer.destinationDir(f, dest: destRoot)
    }
    /// Vero se il file cambia davvero posto o nome.
    func willChange(_ f: OrgFile) -> Bool {
        f.renamed || f.url.deletingLastPathComponent().standardizedFileURL.path != destinationDir(f).standardizedFileURL.path
    }
    /// Nomi nuovi numerati: se più file prendono lo stesso nome nella stessa cartella di arrivo,
    /// diventano « 1», « 2»… in ordine di data (come in Rinomina).
    func numbering(_ list: [OrgFile]) -> [Int: String] {
        guard alsoRename else { return [:] }
        var groups: [String: [OrgFile]] = [:]
        for f in list where !f.newName.isEmpty {
            groups[destinationDir(f).standardizedFileURL.path.lowercased() + "\u{1}" + Renamer.nameKey(f.newName), default: []].append(f)
        }
        var out: [Int: String] = [:]
        for g in groups.values where g.count > 1 {
            let sorted = g.sorted { ($0.ren?.date ?? .distantFuture, $0.name) < ($1.ren?.date ?? .distantFuture, $1.name) }
            for (k, f) in sorted.enumerated() { out[f.id] = Renamer.numbered(f.newName, k + 1) }
        }
        return out
    }

    /// I numeri da mostrare nell'anteprima.
    var numberedNames: [Int: String] {
        let d = discardedIDs
        return numbering(files.filter { !d.contains($0.id) }.map(effective).filter { $0.include })
    }

    var included: [OrgFile] {
        let d = discardedIDs
        let eff = files.filter { !d.contains($0.id) }.map(effective).filter { $0.include }
        let nums = numbering(eff)
        return eff.map { f -> OrgFile in
            guard let n = nums[f.id] else { return f }
            var x = f; x.newName = n; return x
        }.filter { willChange($0) }
    }
    /// File già al loro posto (con il loro nome): non si toccano.
    var alreadyPlaced: Int {
        let d = discardedIDs
        return files.filter { !d.contains($0.id) }.map(effective).filter { $0.include && !willChange($0) }.count
    }
    var renameCount: Int { included.filter { $0.renamed }.count }
    var toTrash: [OrgFile] { let d = discardedIDs; return files.filter { d.contains($0.id) } }
    func file(id: Int) -> OrgFile? { files.first { $0.id == id } }
    func index(of id: Int) -> Int? { files.firstIndex { $0.id == id } }

    struct MiniNode: Identifiable { var id: String { mini }; let mini: String; let indices: [Int]; var dirIndices: [Int] = [] }
    struct MacroNode: Identifiable { var id: String { macro }; let macro: String; let minis: [MiniNode] }

    static func topicOrder(_ a: String, _ b: String) -> Bool {
        if a == "Da smistare" { return false }
        if b == "Da smistare" { return true }
        return a.localizedStandardCompare(b) == .orderedAscending
    }

    /// macro → mini → indici dei file (e delle cartelle spostate intere)
    var tree: [MacroNode] {
        let d = discardedIDs
        struct Key: Hashable { let macro: String; let mini: String }
        var fileMap: [Key: [Int]] = [:]
        var dirMap: [Key: [Int]] = [:]
        for i in files.indices where !d.contains(files[i].id) && wholeDir(files[i]) == nil {
            fileMap[Key(macro: files[i].macro, mini: files[i].mini), default: []].append(i)
        }
        for i in dirs.indices where dirs[i].mode == .whole && !dirs[i].tooBig {
            dirMap[Key(macro: dirs[i].macro, mini: dirs[i].mini), default: []].append(i)
        }
        let keys = Set(fileMap.keys).union(dirMap.keys)
        let macros = Set(keys.map { $0.macro }).sorted(by: Self.topicOrder)
        return macros.map { macro in
            let minis = keys.filter { $0.macro == macro }.map { $0.mini }.sorted(by: Self.topicOrder)
            return MacroNode(macro: macro, minis: minis.map { mini in
                let k = Key(macro: macro, mini: mini)
                return MiniNode(mini: mini, indices: (fileMap[k] ?? []).sorted { files[$0].display < files[$1].display },
                                dirIndices: dirMap[k] ?? [])
            })
        }
    }

    /// Tutte le cartelle di arrivo: quelle che hai già, quelle della proposta e quelle nuove create qui.
    struct TopicNode: Identifiable { var id: String { macro }; let macro: String; let minis: [String] }

    var allTopics: [TopicNode] {
        var map: [String: Set<String>] = [:]
        for (m, list) in diskTopics { map[m, default: []].formUnion(list) }
        for (m, list) in extraTopics { map[m, default: []].formUnion(list) }
        for f in files { map[f.macro, default: []].insert(f.mini) }
        for d in dirs where d.mode == .whole && !d.tooBig { map[d.macro, default: []].insert(d.mini) }
        return map.keys.sorted(by: Self.topicOrder).map { m in
            TopicNode(macro: m, minis: (map[m] ?? []).filter { !$0.isEmpty }.sorted(by: Self.topicOrder))
        }
    }

    /// Quanti file (e cartelle intere) vanno in una cartella di arrivo.
    func count(macro: String, mini: String?) -> Int {
        let d = discardedIDs
        var n = files.filter { !d.contains($0.id) && wholeDir($0) == nil && $0.macro == macro && (mini == nil || $0.mini == mini!) }.count
        n += dirs.filter { $0.mode == .whole && !$0.tooBig && $0.macro == macro && (mini == nil || $0.mini == mini!) }.count
        return n
    }

    var estimate: Double { ClaudeClient.estimateCost(files: files, withExcerpt: includeExcerpt) }

    // MARK: 0. Scelta della cartella

    func chooseCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Riordina questa"
        panel.message = "Scegli la cartella da riordinare (per esempio Documenti › \(NamingPrefs.shared.plan == nil ? "7. PERSONALE › Banche" : "Casa › Bollette"))."
        panel.directoryURL = custom ?? OrgFolder.documents.url
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL else { return }
        if let why = Renamer.refusal(forRoot: url) { message = why; return }
        if Renamer.isProject(url) { message = "Questa cartella sembra un progetto (programmi, siti…): riordinarla lo romperebbe."; return }
        custom = url
        onlyFiles = nil
        // Se la cartella è già dentro Documenti, di solito la si riordina al suo interno.
        customInside = true
        // Solo sottocartelle (tipico di un disco esterno): si guarda anche lì dentro, altrimenti darebbe «0 file».
        if FolderReader.onlySubfolders(url) { customRecursive = true }
        reset()
    }

    /// Cartella o file trascinati dal Finder. true = pronti per la raccolta.
    func useDropped(_ urls: [URL]) -> Bool {
        guard !busy else { return false }
        let (folders, files) = FileDrop.split(urls)
        let url: URL
        if folders.count == 1 && files.isEmpty {
            url = folders[0]
            onlyFiles = nil
            // Cartella trascinata: si prendono anche i file delle sottocartelle (1.8.2), altrimenti
            // una cartella fatta solo di sottocartelle dava «0 file».
            customRecursive = true
        } else if !files.isEmpty && folders.isEmpty {
            guard let parent = FileDrop.commonParent(files) else { return false }
            url = parent
            onlyFiles = Set(files.map { $0.path })
            // File presi da sottocartelle diverse: serve guardare anche dentro le sottocartelle.
            customRecursive = files.contains { $0.deletingLastPathComponent().standardizedFileURL.path != parent.path }
        } else {
            message = "Trascina una sola cartella, oppure solo dei file."
            return false
        }
        if let why = Renamer.refusal(forRoot: url) { onlyFiles = nil; message = why; return false }
        if Renamer.isProject(url) { onlyFiles = nil; message = "Questa cartella sembra un progetto (programmi, siti…): riordinarla lo romperebbe."; return false }
        custom = url
        customInside = true
        reset()
        return true
    }

    func useFolder(_ f: OrgFolder) {
        onlyFiles = nil
        custom = nil
        folder = f
        reset()
    }

    func reset() {
        guard !busy else { return }
        zipsSkipped = false
        files = []; similar = []; dirs = []; selection = []; extraTopics = [:]
        phase = .idle; lastResult = nil; message = nil; claudeUsed = false; exportedURL = nil
        cloudURLs = []; cloudNote = nil; wrongFolder = nil; summary = nil
    }

    // MARK: Zip trovati (1.8.1)

    /// «Salta» premuto: gli zip restano chiusi e il riquadro sparisce.
    @Published var zipsSkipped = false
    var zipsFound: [URL] { zipsSkipped || phase != .ready ? [] : ZipTool.zips(in: files.map(\.url)) }

    /// Apre gli zip trovati, poi rilegge la cartella (anche le sottocartelle, dove ora c'è il contenuto).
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
                if self.custom != nil && !r.opened.isEmpty { self.customRecursive = true }
                self.phase = .idle
                self.collect(log: app.log)
                self.message = ZipTool.summary(r)
            }
        }
    }

    /// La frase da scrivere a Claude nella chat del progetto dopo «Chiedi a Claude».
    var chatPhrase: String {
        let what = unified ? "l'elenco per l'archivio unico" : (custom != nil ? "l'elenco della cartella scelta «\(sourceName)»" : "l'elenco della cartella \(sourceName)")
        return "Ho esportato \(what)\(alsoRename ? ", con i nomi nuovi" : ""), preparami la proposta"
    }

    /// C'è già una proposta di Claude per questa cartella (scritta prima)?
    var proposalExists: Bool { FileManager.default.fileExists(atPath: target.proposalURL.path) }

    /// Ci sono file in sottocartelle sotto mini (cartelle profonde)?
    var hasSubfolders: Bool { files.contains { !$0.sub.isEmpty } }

    var busy: Bool { [.collecting, .asking, .applying].contains(phase) || naming || fetchingCloud }

    // MARK: 1. Raccolta e regole locali

    /// Il registro usato per l'ultima raccolta (per rileggere la cartella dopo il download da iCloud).
    private var collectLog: [LogEntry] = []

    func collect(log: [LogEntry], fetchCloud: Bool = true) {
        collectLog = log
        if fetchCloud { cloudNote = nil }
        phase = .collecting
        message = nil
        lastResult = nil
        claudeUsed = false
        exportedURL = nil
        similar = []
        dirs = []
        selection = []
        extraTopics = [:]
        let folderURL = root
        let all = unified
        let isCustom = custom != nil, inside = customInside || onExternalDisk, recursive = customRecursive, only = onlyFiles
        let recent = usesRecent ? recentDays : 0
        let dest = destRoot
        let names = alsoRename
        Task.detached(priority: .userInitiated) {
            var c: Organizer.Collected
            if all {
                c = Archive.collect(log: log, keepRecentDays: recent)
            } else if isCustom {
                c = Organizer.collectCustom(root: folderURL, recursive: recursive, inside: inside)
                if let only {
                    c.files = c.files.filter { only.contains($0.url.standardizedFileURL.path) }
                    for i in c.files.indices { c.files[i].id = i; c.files[i].dirID = nil }
                    c.dirs = []
                    c.tooMany = false
                }
                if !inside {
                    let topics = Archive.existingTopics()
                    for i in c.files.indices { (c.files[i].macro, c.files[i].mini) = Archive.matchExisting(c.files[i].macro, c.files[i].mini, topics) }
                }
            } else {
                c = Organizer.collect(in: folderURL, keepRecentDays: recent)
            }
            let groups = all ? Archive.localSimilar(c.files.filter { f in
                f.dirID.map { c.dirs.indices.contains($0) && c.dirs[$0].mode == .split } ?? true }) : []
            let topics = all ? Archive.existingTopics() : Organizer.existingTopics(in: dest)
            // Senza Claude: i documenti si leggono qui (in parallelo), poi nomi e cartelle si decidono dal testo.
            if names || NamingPrefs.shared.plan != nil {
                LocalNaming.warm(c.files.map { ($0.url, LocalNaming.fileExt($0.url)) }, style: .of(.organize)) { done, n in
                    Task { @MainActor [weak self] in
                        if self?.phase == .collecting { self?.progress = "Leggo i documenti: \(done) di \(n)…" }
                    }
                }
                LocalNaming.place(&c.files, topics: topics)
            }
            if names {
                for i in c.files.indices {
                    c.files[i].ren = Renamer.localParts(for: c.files[i].url, modified: c.files[i].modified, style: .of(.organize))
                    c.files[i].refreshName(enabled: true)
                }
            }
            let collected = c
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = collected.files
                ReadIssues.shared.publish()
                self.similar = groups
                self.dirs = collected.dirs
                self.diskTopics = topics
                self.skippedCloud = collected.skippedCloud
                self.cloudURLs = collected.cloudURLs
                self.skippedOther = collected.skippedOther
                self.skippedRecent = collected.skippedRecent
                self.tooMany = collected.tooMany
                self.applyRules()
                self.phase = .ready
                self.progress = ""
                if fetchCloud && !collected.cloudURLs.isEmpty {
                    // Alcuni file sono solo su iCloud: li scarico io e rileggo la cartella, così entrano nell'elenco.
                    self.downloadCloud()
                } else {
                    self.afterCollect()
                }
            }
        }
    }

    /// Scarica da iCloud i file rimasti solo nel cloud, poi rilegge la cartella.
    func downloadCloud() {
        let urls = cloudURLs
        guard !urls.isEmpty, !fetchingCloud else { return }
        fetchingCloud = true
        progress = "Scarico da iCloud \(Fmt.number(urls.count)) file…"
        Task.detached(priority: .userInitiated) {
            let o = await CloudFetch.download(urls) { done, n in
                Task { @MainActor [weak self] in
                    if self?.fetchingCloud == true { self?.progress = "Scarico da iCloud: \(done) di \(n) file…" }
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.fetchingCloud = false
                self.progress = ""
                let note = CloudFetch.leftText(o)
                if !o.fetched.isEmpty {
                    self.collect(log: self.collectLog, fetchCloud: false)
                    self.cloudNote = (o.fetched.count == 1 ? "1 file era solo su iCloud: l'ho scaricato." : "\(Fmt.number(o.fetched.count)) file erano solo su iCloud: li ho scaricati.")
                        + (note.map { " " + $0 } ?? "")
                } else {
                    self.cloudNote = note
                    self.afterCollect()
                }
            }
        }
    }

    /// Avviso sul download da iCloud (mostrato nel passo 1).
    @Published var cloudNote: String?

    /// Dopo una raccolta: se aspettavi di caricare la proposta di Claude in un'altra cartella, la carico ora.
    private func afterCollect() {
        if importWhenReady {
            importWhenReady = false
            importFromChat()
        }
    }
    /// Carica la proposta di Claude appena la cartella è pronta (dopo «Apri quella cartella»).
    private var importWhenReady = false

    // MARK: 1b. Riordino + Rinomina

    private func alsoRenameChanged() {
        if !alsoRename {
            for i in files.indices { files[i].nameEdited = false; files[i].refreshName(enabled: false) }
            return
        }
        guard !files.isEmpty else { return }
        let snapshot = files.map { ($0.id, $0.url, $0.modified, $0.ren) }
        naming = true
        progress = "Preparo i nomi nuovi…"
        Task.detached(priority: .userInitiated) {
            var parts: [Int: RenParts] = [:]
            LocalNaming.warm(snapshot.map { ($0.1, LocalNaming.fileExt($0.1)) }, style: .of(.organize)) { done, n in
                Task { @MainActor [weak self] in
                    if self?.naming == true { self?.progress = "Leggo i documenti: \(done) di \(n)…" }
                }
            }
            for (id, url, modified, existing) in snapshot {
                if let existing { parts[id] = existing; continue }
                if let p = Renamer.localParts(for: url, modified: modified, style: .of(.organize)) { parts[id] = p }
            }
            let result = parts
            await MainActor.run { [weak self] in
                guard let self else { return }
                for i in self.files.indices {
                    if self.files[i].ren == nil { self.files[i].ren = result[self.files[i].id] }
                    self.files[i].refreshName(enabled: self.alsoRename)
                }
                self.applyRules()
                self.naming = false
                self.progress = ""
            }
        }
    }

    /// Lo stile dei nomi è cambiato nelle impostazioni.
    func refreshNames() {
        for i in files.indices { files[i].refreshName(enabled: alsoRename) }
    }

    /// Le correzioni scritte a mano, da ricordare dopo lo spostamento.
    private static func lessons(_ list: [OrgFile]) -> [NamingPrefs.Lesson] {
        list.compactMap { f in
            guard f.renamed, let r = f.ren else { return nil }
            guard f.nameEdited else {
                return .init(localDesc: r.desc, localEnte: r.ente, desc: r.desc, ente: r.ente, corrected: false)
            }
            var stem = Renamer.stem(URL(fileURLWithPath: "/" + f.newName)), ente = ""
            if let g = stem.range(of: #"^\[[^\]]+\]\s*"#, options: .regularExpression) {
                ente = String(stem[g]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                stem = String(stem[g.upperBound...])
            }
            let s = NameStyle.of(.organize).split(stem: stem, ext: r.ext)
            let desc = (s?.rest ?? Renamer.parse(stem: stem).rest).trimmingCharacters(in: .whitespaces)
            if ente.isEmpty { ente = s?.ente ?? "" }
            return .init(localDesc: r.desc, localEnte: r.ente, desc: desc, ente: ente, corrected: true)
        }
    }

    /// Cambia a mano il nome nuovo di un file (vuoto = torna alla proposta).
    func setName(id: Int, to text: String) {
        guard let i = index(of: id) else { return }
        var t = Renamer.clean(text)
        // Le parentesi quadre dell'ente sono ammesse qui: le rimetto se le avevi scritte.
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("["), let close = text.firstIndex(of: "]") {
            let ente = Renamer.clean(String(text[text.index(after: text.startIndex)..<close]))
            let rest = Renamer.clean(String(text[text.index(after: close)...]))
            t = ente.isEmpty ? rest : "[\(ente)] \(rest)"
        } else if NameStyle.of(.organize).parentesi, !NameStyle.of(.organize).isOriginal,
                  let open = text.firstIndex(of: "["), let close = text[open...].firstIndex(of: "]") {
            // Stili con chi in mezzo o in fondo: «2026-03 [Enel] Bolletta luce».
            t = [Renamer.clean(String(text[..<open])), "[" + Renamer.clean(String(text[text.index(after: open)..<close])) + "]",
                 Renamer.clean(String(text[text.index(after: close)...]))].filter { !$0.isEmpty && $0 != "[]" }.joined(separator: " ")
        }
        if t.isEmpty {
            files[i].nameEdited = false
            files[i].refreshName(enabled: alsoRename)
            return
        }
        let ext = files[i].ren?.ext ?? Renamer.realExt(files[i].url)
        if !ext.isEmpty && (t as NSString).pathExtension.lowercased() != ext { t += ".\(ext)" }
        files[i].newName = t
        files[i].nameEdited = true
    }

    // MARK: 1c. Spostamenti a mano

    /// Sposta (nella proposta) i file indicati in macro › mini. Le regole e Claude non li cambiano più.
    func assign(ids: [Int], macro: String, mini: String) {
        let m = Organizer.cleanTopic(macro, fallback: "Da smistare")
        let n = mini.isEmpty ? "" : Organizer.cleanTopic(mini, fallback: "Vari")
        let set = Set(ids)
        for i in files.indices where set.contains(files[i].id) {
            files[i].macro = m
            files[i].mini = n
            if !keepSubfolders { files[i].sub = "" }
            files[i].manual = true
            files[i].rule = nil
            // Un file di una cartella «intera» spostato a mano esce dalla cartella e va per conto suo.
            if let d = wholeDir(files[i]), let di = dirs.firstIndex(where: { $0.id == d.id }) {
                if dirs[di].splittable { dirs[di].mode = .split } else { files[i].dirID = nil }
            }
        }
        selection.subtract(set)
        message = "\(set.count == 1 ? "1 file andrà" : "\(Fmt.number(set.count)) file andranno") in \(n.isEmpty ? m : "\(m) › \(n)")."
    }

    func assignDir(_ id: Int, macro: String, mini: String) {
        guard let di = dirs.firstIndex(where: { $0.id == id }), !dirs[di].tooBig else { return }
        dirs[di].mode = .whole
        dirs[di].macro = Organizer.cleanTopic(macro, fallback: "Da smistare")
        dirs[di].mini = Organizer.cleanTopic(mini, fallback: Archive.cleanName(dirs[di].name))
    }

    /// Cosa si trascina: i file selezionati (se il file trascinato è tra questi) oppure solo lui.
    func dragPayload(for id: Int) -> String {
        let ids = selection.contains(id) ? Array(selection).sorted() : [id]
        return "neatnik-file:" + ids.map(String.init).joined(separator: ",")
    }

    func dragPayload(dir id: Int) -> String { "neatnik-dir:\(id)" }

    /// Rilascio su una cartella di arrivo. Vero se il contenuto era nostro.
    @discardableResult
    func drop(_ items: [String], macro: String, mini: String) -> Bool {
        var ids: [Int] = []
        var used = false
        for s in items {
            if s.hasPrefix("neatnik-file:") {
                ids += s.dropFirst("neatnik-file:".count).split(separator: ",").compactMap { Int($0) }
                used = true
            } else if s.hasPrefix("neatnik-dir:"), let id = Int(s.dropFirst("neatnik-dir:".count)) {
                assignDir(id, macro: macro, mini: mini)
                used = true
            }
        }
        if !ids.isEmpty { assign(ids: ids, macro: macro, mini: mini) }
        return used
    }

    /// Crea (nella proposta) una cartella nuova. Sul disco nasce solo quando ci sposti dei file.
    func addTopic(macro: String, mini: String) {
        let m = Organizer.cleanTopic(macro, fallback: "Da smistare")
        let n = mini.trimmingCharacters(in: .whitespaces).isEmpty ? "" : Organizer.cleanTopic(mini, fallback: "Vari")
        var list = extraTopics[m] ?? []
        if !n.isEmpty && !list.contains(n) { list.append(n) }
        extraTopics[m] = list
    }

    func toggleSelection(_ id: Int) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    // MARK: 1d. Regole personali

    func saveRules() {
        OrgRules.save(rules)
        applyRules()
    }

    func upsert(_ rule: OrgRule) {
        if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i] = rule } else { rules.append(rule) }
        saveRules()
    }

    func deleteRule(_ id: UUID) {
        rules.removeAll { $0.id == id }
        saveRules()
    }

    func moveRule(_ id: UUID, by delta: Int) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        let j = i + delta
        guard rules.indices.contains(j) else { return }
        rules.swapAt(i, j)
        saveRules()
    }

    /// I file dell'elenco attuale che rispettano la regola (anteprima, come in Hazel).
    func matching(_ rule: OrgRule) -> [OrgFile] {
        var r = rule
        r.attiva = true
        return files.filter { r.matches($0) }
    }

    /// Applica le regole attive (la prima che vale vince). I file spostati a mano restano dove li hai messi.
    func applyRules() {
        defer { applyJunk(); applyAutoRules() }
        guard rulesActive else {
            for i in files.indices { files[i].rule = nil }
            return
        }
        for i in files.indices {
            files[i].rule = nil
            guard !files[i].manual, wholeDir(files[i]) == nil,
                  let r = OrgRules.first(for: files[i], in: rules) else { continue }
            let topics = diskTopics
            let (m, n) = Archive.matchExisting(Organizer.cleanTopic(r.macro, fallback: "Da smistare"),
                                               r.mini.isEmpty ? "" : Organizer.cleanTopic(r.mini, fallback: "Vari"), topics)
            files[i].macro = m
            files[i].mini = n
            if !keepSubfolders { files[i].sub = "" }
            files[i].rule = r.contiene
            if alsoRename, var parts = files[i].ren, !files[i].nameEdited {
                if !r.ente.isEmpty { parts.ente = Renamer.clean(r.ente) }
                if !r.descrizione.isEmpty { parts.desc = Renamer.clean(r.descrizione) }
                files[i].ren = parts
                files[i].refreshName(enabled: true)
            }
        }
    }

    /// Regole automatiche (1.10), senza bisogno di chiederle a Claude:
    /// 1. le cartelle NUOVE hanno le maiuscole del formato scelto (quelle che esistono già tengono il loro nome);
    /// 2. con 5 o più video nella stessa cartella insieme ad altri file, i video vanno in «Video» (e le immagini in «Immagini»).
    private func applyAutoRules() {
        let topics = diskTopics
        let fold = OrgRules.fold
        let folderStyle = NamingPrefs.shared.names(.organize).cartelle
        let existingMacros = Set(topics.keys.map(fold))
        let ownMacros = Set((NamingPrefs.shared.plan?.folderNames ?? []).map(fold))
        let check = WordCheck.checker
        // Nomi propri da non toccare: gli enti dei nomi nuovi (es. «[Mario Rossi] Compenso…»).
        let enti = Set(files.compactMap { $0.ren?.ente }.filter { !$0.isEmpty }.flatMap { $0.components(separatedBy: " ") })
        for i in files.indices where !files[i].manual && files[i].macro != Organizer.junkFolder {
            let macro = files[i].macro
            // I nomi scelti nelle impostazioni restano come li ha scritti la persona.
            if !existingMacros.contains(fold(macro)), !ownMacros.contains(fold(macro)) {
                files[i].macro = folderStyle.apply(macro, keep: enti, isCommon: check)
            }
            let mini = files[i].mini
            let minis = Set((topics.first { fold($0.key) == fold(files[i].macro) }?.value ?? []).map(fold))
            if !mini.isEmpty, !minis.contains(fold(mini)), !Organizer.peopleParents.contains(fold(files[i].macro)) {
                let own = Set((files[i].ren?.ente ?? "").components(separatedBy: " "))
                files[i].mini = folderStyle.apply(mini, keep: enti.union(own), isCommon: check)
            }
        }
        // Video e immagini (1.10.5): la sottocartella «Video» (e «Immagini») serve solo se nella stessa cartella
        // finiscono anche file di altro tipo. Una cartella di soli video (es. un corso) resta senza passaggio in più.
        for i in files.indices where files[i].autoVideo && !files[i].manual {
            files[i].sub = ""; files[i].autoVideo = false
        }
        var groups: [String: [Int]] = [:]
        for i in files.indices where !files[i].manual && files[i].sub.isEmpty
            && wholeDir(files[i]) == nil && files[i].macro != Organizer.junkFolder {
            groups["\(fold(files[i].macro))|\(fold(files[i].mini))", default: []].append(i)
        }
        for (_, idx) in groups {
            let f0 = files[idx[0]]
            let videos = idx.filter { files[$0].kind == "Video" }
            let images = idx.filter { files[$0].kind == "Immagini" }
            guard videos.count < idx.count else { continue }   // solo video: niente sottocartella
            if videos.count >= Organizer.videoThreshold && !Organizer.isVideoFolder(f0.macro) && !Organizer.isVideoFolder(f0.mini) {
                for i in videos { files[i].sub = "Video"; files[i].autoVideo = true }
            }
            // Immagini a parte solo se accanto ci sono anche video (Ignazio: «metti Video e poi Immagini»).
            if videos.count >= Organizer.videoThreshold && images.count >= Organizer.videoThreshold
                && !Organizer.isImageFolder(f0.macro) && !Organizer.isImageFolder(f0.mini) {
                for i in images { files[i].sub = "Immagini"; files[i].autoVideo = true }
            }
        }
    }

    /// I file di servizio dello scanner vanno tutti in «Da eliminare» (in cima alla cartella di arrivo), senza nome nuovo.
    /// Vince su regole e Claude; uno spostato a mano resta dove l'hai messo.
    private func applyJunk() {
        for i in files.indices where !files[i].manual && Organizer.isScannerJunk(files[i].url) {
            files[i].macro = Organizer.junkFolder
            files[i].mini = ""
            files[i].sub = ""
            files[i].byClaude = false
            files[i].rule = "file dello scanner"
            files[i].ren = nil
            files[i].nameEdited = false
            files[i].refreshName(enabled: false)
        }
    }

    // MARK: 2. Proposta di Claude (facoltativa)

    func saveKey(_ key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        hasKey = KeychainStore.save(k)
        message = hasKey ? "Chiave salvata nel Portachiavi." : "Non sono riuscito a salvare la chiave."
    }

    func forgetKey() {
        KeychainStore.delete()
        hasKey = false
    }

    func askClaude() {
        guard let key = KeychainStore.load() else { hasKey = false; return }
        phase = .asking
        message = nil
        let snapshot = files
        let withExcerpt = includeExcerpt
        let folderName = unified ? "Download, Scrivania e Documenti (archivio unico: tutto andrà in Documenti)" : sourceName
        let startTopics: [String: Set<String>] = unified ? Archive.existingTopics().mapValues { Set($0) } : [:]
        Task.detached(priority: .userInitiated) { [weak self] in
            var working = snapshot
            if withExcerpt {
                for i in working.indices {
                    let name = working[i].name
                    await MainActor.run { [weak self] in self?.progress = "Leggo le prime righe: \(name)" }
                    working[i].excerpt = Organizer.excerpt(for: working[i].url, ocr: true)
                }
            }
            let client = ClaudeClient(apiKey: key)
            var existing = startTopics
            var total = ClaudeClient.Usage()
            var errorText: String?
            let batches = stride(from: 0, to: working.count, by: ClaudeClient.batchSize).map {
                Array(working[$0..<min($0 + ClaudeClient.batchSize, working.count)])
            }
            for (n, batch) in batches.enumerated() {
                await MainActor.run { [weak self] in
                    self?.progress = "Claude sta proponendo gli argomenti… gruppo \(n + 1) di \(batches.count)"
                }
                do {
                    let (map, usage) = try await client.categorize(folder: folderName, files: batch,
                                                                   existing: existing, withExcerpt: withExcerpt)
                    total.input += usage.input
                    total.output += usage.output
                    for f in batch {
                        guard let pair = map[f.id], let idx = working.firstIndex(where: { $0.id == f.id }) else { continue }
                        let (macro, mini) = pair
                        working[idx].macro = macro
                        working[idx].mini = mini
                        working[idx].byClaude = true
                        existing[macro, default: []].insert(mini)
                    }
                } catch {
                    errorText = error.localizedDescription
                    break
                }
            }
            let result = working
            let cost = total.cost
            let err = errorText
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = result
                self.spent += cost
                self.claudeUsed = result.contains { $0.byClaude }
                self.message = err.map { "Claude non ha completato: \($0) I file rimasti hanno la proposta locale." }
                    ?? "Proposta di Claude pronta. Costo effettivo: \(Self.dollars(cost))."
                self.phase = .ready
            }
        }
    }

    // MARK: 2b. Claude in chat (con l'abbonamento, senza chiave)

    func exportForChat() {
        let snapshot = files, t = target, withExcerpt = includeExcerpt, groups = similar, folders = dirs
        let names = alsoRename, activeRules = rulesActive ? rules : []
        let truncated = tooMany, keepSub = keepSubfolders
        progress = "Preparo l'elenco per Claude…"
        Task.detached(priority: .userInitiated) {
            let r = ChatHandoff.export(files: snapshot, target: t, withExcerpt: withExcerpt, similar: groups, dirs: folders,
                                       rename: names, rules: activeRules, truncated: truncated, keepSub: keepSub,
                                       progress: { d, n in
                                           Task { @MainActor [weak self] in
                    // Un avanzamento arrivato in ritardo, a lavoro finito, non deve lasciare la scritta (e i pulsanti bloccati).
                    if self?.progress.isEmpty == false { self?.progress = "Leggo l'inizio dei file: \(d) di \(n)…" }
                }
                                       })
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.progress = ""
                switch r {
                case .success(let url):
                    self.exportedURL = url
                    self.message = nil
                case .failure(let e):
                    self.message = "Non sono riuscito a scrivere l'elenco: \(e.text)"
                }
            }
        }
    }

    /// Riepilogo dell'ultimo spostamento (1.10).
    @Published var summary: WorkSummary?
    /// Nomi della proposta di Claude che non sono nella cartella (per il riepilogo).
    private var lastUnknown: [String] = []

    /// La proposta caricata era per un'altra cartella (1.10): quale.
    @Published var wrongFolder: URL?

    /// Apre la cartella giusta per la proposta di Claude e la carica appena è pronta.
    func openWrongFolder(log: [LogEntry]) {
        guard let url = wrongFolder, !busy else { return }
        let subs = ChatHandoff.proposalUsesSubfolders(target.proposalURL)
        wrongFolder = nil
        custom = url
        onlyFiles = nil
        customInside = true
        if subs { customRecursive = true }
        reset()
        importWhenReady = true
        collect(log: log)
    }

    func importFromChat() {
        let t = target
        wrongFolder = nil
        if !t.unified, let other = ChatHandoff.otherFolder(proposal: t.proposalURL, inventory: t.inventoryURL, here: t.path) {
            // Due cartelle con lo stesso nome (es. due «Pagamenti»): non applico la proposta a quella sbagliata.
            wrongFolder = other
            message = nil
            return
        }
        let r = ChatHandoff.importProposal(from: t.proposalURL, into: &files, similar: &similar, dirs: &dirs, target: t,
                                           keepSub: keepSubfolders)
        switch r {
        case .success(let res):
            claudeUsed = res.applied > 0
            exportedURL = nil
            if res.renamed > 0 && !alsoRename {
                // I nomi di Claude ci sono già: accendo «anche i nomi» senza ricalcolare quelli locali sopra i suoi.
                UserDefaults.standard.set(true, forKey: "organizza.rinomina")
                alsoRename = true
            }
            applyRules()
            var text = "Proposta di Claude importata: \(res.applied) file assegnati."
            if res.renamed > 0 { text += " \(res.renamed) nomi nuovi." }
            if res.notCovered > 0 { text += " \(res.notCovered) file restano con la proposta locale." }
            if res.dirs > 0 { text += " \(res.dirs) cartelle esistenti sistemate." }
            if res.similarGroups > 0 { text += " Claude ha trovato \(res.similarGroups) gruppi di file simili: scegli tu quale tenere." }
            if !res.unknown.isEmpty { text += " \(res.unknown.count) nomi ignorati perché non sono nella cartella." }
            lastUnknown = res.unknown
            message = text
        case .failure(let e):
            message = e.text
        }
    }

    // MARK: 3. Spostamento

    /// Lo spettacolo animato in corso (anteprima o spostamento vero), mostrato in un foglio.
    @Published var show: MoveShow?

    /// Anteprima animata: simula gli spostamenti senza toccare nessun file.
    func startPreview() {
        let s = MoveShow(mode: .preview, toMove: included, toTrash: unified ? toTrash : [], unified: unified,
                         sourceName: sourceName, byClaude: claudeUsed)
        show = s
        s.runPreview()
    }

    func closeShow() {
        show?.stop()
        show = nil
    }

    func apply(into app: AppModel) {
        let toMove = included
        let unchecked = files.filter { !$0.include && !discardedIDs.contains($0.id) }.map(\.name)
        let skippedAtStart = (other: skippedOther, recent: skippedRecent)
        let unknown = lastUnknown
        let trash = unified ? toTrash : []
        guard !toMove.isEmpty || !trash.isEmpty else { return }
        phase = .applying
        show?.stop()
        let live = MoveShow(mode: .live, toMove: toMove, toTrash: trash, unified: unified, sourceName: sourceName, byClaude: claudeUsed)
        show = live
        let pace = live.pace
        let rootURL = root
        let dest = destRoot
        let recursive = custom != nil && customRecursive
        let all = unified
        let opID = UUID()
        // Cartelle per argomento create dai riordini precedenti (dal registro): se restano vuote, vanno nel Cestino.
        let earlierDirs: Set<URL> = all ? Self.riordinoDirs(app.log) : []
        Task.detached(priority: .userInitiated) { [weak self] in
            // 0. File tornati «solo su iCloud» nel frattempo (macOS libera spazio da solo): li riscarico prima di spostarli.
            let cloudNow = toMove.map(\.url).filter { CloudFetch.stillCloud($0) }
            if !cloudNow.isEmpty {
                _ = await CloudFetch.download(cloudNow) { done, n in
                    Task { @MainActor [weak self] in self?.progress = "Scarico da iCloud: \(done) di \(n) file…" }
                }
            }
            // 1. I file simili scartati vanno nel Cestino (annotati, si possono ripristinare).
            let trashed = Cleaner.run(trash.map { CleanupItem(url: $0.url, size: $0.size, category: .similar, reason: "Simile a un altro file") },
                                      operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    if i % max(1, trash.count / 200) == 0 { self?.progress = "Cestino \(i + 1) di \(trash.count) · \(name)" }
                    live.launch(i)
                }
                pace.wait()
            }
            // 2. Gli altri vanno nel loro argomento.
            let progress: (Int, String) -> Void = { i, name in
                Task { @MainActor [weak self] in
                    if i % max(1, toMove.count / 200) == 0 { self?.progress = "Sposto \(i + 1) di \(toMove.count) · \(name)" }
                    live.launch(trash.count + i)
                }
                pace.wait()
            }
            var result = all ? Archive.apply(toMove, operationID: opID, progress: progress)
                             : Organizer.apply(toMove, source: rootURL, dest: dest, recursive: recursive, operationID: opID, progress: progress)
            if all { Archive.removeEmptyDirs(earlierDirs) }
            let trashedCount = trashed.moved.count
            result.failed.append(contentsOf: trashed.failed)
            let allMoved = trashed.moved + result.moved
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: allMoved)
                CleanupLog.save(app.log)
                guard let self else { return }
                self.lastResult = result
                self.lastTrashed = trashedCount
                let gone = Set(allMoved.map { $0.originalPath })
                let failedPaths = Set(result.failed.map { $0.item.url.path })
                NamingPrefs.shared.learn(Self.lessons(toMove.filter { gone.contains($0.url.path) }))
                let movedIDs = Set(toMove.filter { !failedPaths.contains($0.url.path) }.map { $0.id })
                // Tolgo dall'elenco i file spostati (e quelli che erano già al loro posto).
                self.files.removeAll { gone.contains($0.url.path) || (all && movedIDs.contains($0.id)) }
                let ids = Set(self.files.map { $0.id })
                let dirsLeft = Set(self.files.compactMap { $0.dirID })
                self.dirs = self.dirs.filter { $0.tooBig || dirsLeft.contains($0.id) }
                self.similar = self.similar.compactMap { g in
                    var g = g
                    g.members = g.members.filter { ids.contains($0) }
                    if let k = g.keep, !ids.contains(k) { g.keep = nil }
                    return g.members.count > 1 ? g : nil
                }
                self.phase = .ready
                let topics = Set(toMove.filter { !failedPaths.contains($0.url.path) }.map { $0.macro }).count
                self.selection = []
                let renamedN = toMove.filter { $0.renamed && !failedPaths.contains($0.url.path) }.count
                var text = "\(Fmt.number(result.moved.count)) file spostati in \(topics) argomenti."
                if renamedN > 0 { text += " \(renamedN) con il nome nuovo." }
                if trashedCount > 0 { text += " \(trashedCount) file simili nel Cestino." }
                if !result.failed.isEmpty { text += " \(result.failed.count) lasciati dove erano (dettagli nella pagina Organizza)." }
                // Riepilogo (1.10): spostati, saltati e perché.
                var sum = WorkSummary(title: "Riepilogo: \(Fmt.number(result.moved.count)) file spostati")
                sum.lines.append(.init(icon: "checkmark.circle.fill", ok: true,
                                       text: "\(Fmt.number(result.moved.count)) file spostati in \(topics) cartelle" + (renamedN > 0 ? ", \(renamedN) con il nome nuovo." : ".")))
                if trashedCount > 0 {
                    sum.lines.append(.init(icon: "trash.fill", ok: true, text: "\(trashedCount) file simili messi nel Cestino.",
                                           files: trashed.moved.map(\.name)))
                }
                sum.lines += WorkSummary.failures(result.failed)
                if !unchecked.isEmpty {
                    sum.lines.append(.init(icon: "square", ok: false, text: "\(unchecked.count) non spostati: hai tolto tu la spunta.", files: unchecked))
                }
                let cloudLeft = self.cloudURLs.filter { CloudFetch.stillCloud($0) }
                if !cloudLeft.isEmpty {
                    sum.lines.append(.init(icon: "icloud", ok: false, text: "\(cloudLeft.count) non spostati: sono ancora solo su iCloud (non si sono scaricati).",
                                           files: cloudLeft.map(\.lastPathComponent)))
                }
                if skippedAtStart.recent > 0 {
                    sum.lines.append(.init(icon: "clock", ok: false, text: "\(skippedAtStart.recent) lasciati dove sono perché arrivati negli ultimi \(self.recentDays) giorni."))
                }
                if skippedAtStart.other > 0 {
                    sum.lines.append(.init(icon: "lock", ok: false, text: "\(skippedAtStart.other) mai toccati: file di sistema, di programmi o progetti, o modificati nell'ultimo minuto (forse ancora in download o aperti)."))
                }
                if !unknown.isEmpty {
                    sum.lines.append(.init(icon: "questionmark.circle", ok: false,
                                           text: "\(unknown.count) nomi della proposta di Claude non erano nella cartella (forse già spostati o rinominati).",
                                           files: unknown))
                }
                self.summary = sum
                // Lascio finire gli ultimi voli prima del riepilogo.
                DispatchQueue.main.asyncAfter(deadline: .now() + MoveShow.flightTime + 0.1) {
                    live.finish(summary: text)
                }
            }
        }
    }
    @Published var lastTrashed = 0

    /// Le cartelle in cui i riordini (non annullati) hanno messo dei file.
    static func riordinoDirs(_ log: [LogEntry]) -> Set<URL> {
        Set(log.filter { $0.category == "Riordino" && !$0.restored }
            .map { URL(fileURLWithPath: $0.trashPath).deletingLastPathComponent().standardizedFileURL })
    }

    /// Mette nel Cestino le cartelle per argomento create dall'app in Download e Scrivania
    /// che ora sono vuote. Solo quelle, solo se vuote.
    func removeEmptyFolders(log: [LogEntry]) {
        let dirs = Self.riordinoDirs(log)
        Task.detached(priority: .userInitiated) {
            let n = Archive.removeEmptyDirs(dirs)
            await MainActor.run { [weak self] in
                self?.message = n > 0 ? "Messe nel Cestino \(n) cartelle vuote create dai riordini precedenti in Download e Scrivania."
                                      : "Nessuna cartella vuota creata dall'app in Download e Scrivania."
            }
        }
    }

    static func dollars(_ d: Double) -> String {
        d < 0.01 ? "meno di 1 centesimo di dollaro" : String(format: "circa %.2f $", d)
    }
}
