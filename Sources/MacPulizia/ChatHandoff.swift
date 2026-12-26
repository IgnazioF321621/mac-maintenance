import Foundation

/// Scambio di file con Claude in chat (usando l'abbonamento, senza chiave API).
/// 1. L'app scrive  ~/PuliziaMac/organizza/inventario-<cartella>.json
/// 2. Claude legge l'inventario e scrive  ~/PuliziaMac/organizza/proposta-<cartella>.json
/// 3. L'app importa la proposta, la controlla e la mostra in anteprima.
/// Il formato è descritto in docs/organizza-formato.md.
struct HandoffError: Error { let text: String; init(_ t: String) { text = t } }

/// Cosa si sta riordinando: una delle cartelle fisse, l'archivio unico o una cartella scelta da te.
struct HandoffTarget {
    let slug: String
    /// Nome mostrato e scritto nell'inventario ("Download", "Tutte", "Banche"…).
    let name: String
    let path: String
    let unified: Bool
    /// I file si indicano con "percorso" (archivio unico e cartella scelta) invece che con "nome".
    let byPath: Bool
    /// Dove finiranno le cartelle per argomento.
    let destination: URL

    static func preset(_ f: OrgFolder) -> HandoffTarget {
        HandoffTarget(slug: ChatHandoff.slug(f), name: f.rawValue, path: f.url.path, unified: f == .all,
                      byPath: f == .all, destination: f == .all ? Archive.destination : f.url)
    }

    static func custom(_ root: URL, destination: URL) -> HandoffTarget {
        HandoffTarget(slug: "cartella", name: root.lastPathComponent, path: root.path, unified: false,
                      byPath: true, destination: destination)
    }

    var inventoryURL: URL { ChatHandoff.folder.appendingPathComponent("inventario-\(slug).json") }
    var proposalURL: URL { ChatHandoff.folder.appendingPathComponent("proposta-\(slug).json") }
    var existingTopics: [String: [String]] {
        unified ? Archive.existingTopics() : Organizer.existingTopics(in: destination)
    }
}

enum ChatHandoff {
    static var folder: URL { Safety.home.appendingPathComponent("PuliziaMac/organizza", isDirectory: true) }

    static func slug(_ f: OrgFolder) -> String {
        switch f { case .downloads: return "download"; case .desktop: return "scrivania"; case .documents: return "documenti"; case .all: return "tutte" }
    }
    static func inventoryURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("inventario-\(slug(f)).json") }
    static func proposalURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("proposta-\(slug(f)).json") }

    static let instructions = """
    ISTRUZIONI PER CLAUDE
    Questa cartella serve a Neatnik per farsi aiutare da Claude a riordinare i file.
    Per ogni file inventario-<cartella>.json scrivi accanto un file proposta-<cartella>.json.
    Il formato completo è in docs/organizza-formato.md nel repository mac-maintenance.

    ARCHIVIO UNICO (inventario-tutte.json, "versione": 2)
    Contiene i file di Download, Scrivania e Documenti. Tutti finiranno in Documenti/<macro>/<mini>.
    Riusa gli "argomentiEsistenti" (le cartelle già presenti in Documenti) quando sono adatti.
    {
      "versione": 2,
      "cartella": "Tutte",
      "assegnazioni": [
        { "percorso": "<percorso esatto dell'inventario, es. Download/Casa/x.pdf>", "macro": "Casa", "mini": "Bollette" }
      ],
      "simili": [
        { "file": ["Download/CV_v2.pdf", "Scrivania/CV_finale.pdf"], "tieni": "Scrivania/CV_finale.pdf", "motivo": "Due versioni del CV" }
      ]
    }
    "cartelle" (facoltativo): per ogni cartella già esistente in Download o Scrivania (elenco "cartelle" dell'inventario)
      { "percorso": "Download/Dati ChatGPT", "modo": "intera", "macro": "Tecnologia e AI", "mini": "Dati ChatGPT" }
    "intera" = la cartella va tutta in Documenti/<macro>/<mini>, con le sue sottocartelle (per progetti, esportazioni, corsi).
    "smista" = solo se "smistabile": true; i suoi file seguono le "assegnazioni" (per cartelle-argomento come "Banca & Finanza").
    Unisci gli argomenti che si sovrappongono (es. "Banca & Finanza" e "Finanze") in un solo albero.
    "simili" è facoltativo: gruppi di file che sono copie o versioni dello stesso documento.
    "tieni" è quello da conservare (null = tienili tutti). Parti da "similiLocali" dell'inventario.

    CARTELLA SCELTA (inventario-cartella.json, "versione": 2, "modalita": "cartella-scelta")
    Una cartella qualsiasi scelta da Ignazio. Come l'archivio unico ma senza "simili" e "cartelle":
    { "versione": 2, "cartella": "<nome della cartella>", "percorso": "<il percorso COMPLETO copiato dall'inventario>",
      "assegnazioni": [ { "percorso": "<percorso esatto>", "macro": "…", "mini": "…" } ] }
    Il "percorso" in cima serve all'app per capire se la proposta è per un'altra cartella con lo stesso nome: scrivilo sempre.
    Le cartelle per argomento si creano in "destinazione". Riusa gli "argomentiEsistenti".
    Se un file è già nella cartella giusta, rimetti la sua macro e mini attuali.
    CARTELLE PROFONDE: "sottocartella" nell'inventario è dove sta il file sotto mini (es. "Emessi/2008/05_mag").
    Con "mantieniSottocartelle": true l'app la conserva anche se cambi macro/mini: non appiattire anni e mesi.
    Per cambiarla scrivi "sottocartella" nell'assegnazione (es. "2008/05", "" = direttamente in mini).
    Per mettere TUTTI i file direttamente in macro/mini, senza le loro vecchie sottocartelle (anni, mesi),
    scrivi in cima alla proposta "mantieniSottocartelle": false.
    "troncato": true = l'elenco non contiene tutti i file della cartella: dillo a Ignazio.

    UNA SOLA CARTELLA (inventario-download.json ecc., "versione": 1)
    { "versione": 1, "cartella": "Download", "assegnazioni": [ { "nome": "<nome esatto>", "macro": "Lavoro", "mini": "Clienti Rossi" } ] }

    RIORDINO + RINOMINA (inventario con "rinomina": true)
    In ogni assegnazione aggiungi anche il nome nuovo, come in Rinomina:
    "descrizione" (1-2 parole, es. "Luce", "Estratto conto"), "ente" (chi: "Enegan", "BAPR", "" se nessuno),
    "data" (data del documento, AAAA-MM-GG, oppure null; "" = nome senza data, es. libri), "dopo" (facoltativo: "Fattura", "Saldo").
    L'app compone "[Ente] AAAA-MM Descrizione dopo.ext". "nomeLocale" è la proposta dell'app.

    REGOLE DI IGNAZIO ("regole" nell'inventario): rispettale sempre; i file con "regola" hanno già la cartella giusta.

    NOMI DELLE CARTELLE: solo l'iniziale maiuscola («Bollette luce», non «Bollette Luce» né «BOLLETTE LUCE»);
    sigle e marchi restano come sono (FIN, XS, eSpring); le cartelle numerate in cima («3. BUSINESS») non si toccano.
    VIDEO DI LAVORO: restano nella cartella dell'attività; se nella stessa cartella ci sono anche altri file, con 5 o più video l'app li mette da sola in «Video» (e le immagini in «Immagini»); una cartella di soli video resta senza sottocartella. Non proporre tu «Video» per cartelle di soli video.
    «Filmati» è solo per i video personali.
    ENTI, PERSONE, FORNITORI: hanno una cartella propria appena ci sono almeno 2 file dello stesso ente o fonte;
    un file da solo va nella cartella generale della sua categoria (es. «Fornitori/Vari»), con il nome «[Ente] …».

    Regole: nomi di argomento brevi in italiano (max 3 parole, senza / e :), al massimo 10 macro in tutto,
    file poco chiari in "Da smistare" / "Vari". Non spostare né cancellare file: lo fa l'app dopo l'approvazione.
    """

    struct InventoryFile: Codable {
        var percorso: String? = nil
        let nome: String
        let tipo: String
        let dimensione: Int64
        let modificato: String?
        let estratto: String?
        let propostaLocale: String
        var nomeLocale: String? = nil
        var regola: String? = nil
        /// Le cartelle sotto macro/mini dove sta ora il file (es. "Emessi/2008/05_mag"), se ce ne sono.
        var sottocartella: String? = nil
    }
    struct FolderEntry: Codable {
        let percorso: String
        let numeroFile: Int
        let dimensione: Int64
        let sottocartelle: [String]
        let esempi: [String]
        let smistabile: Bool
        let propostaLocale: String
    }
    struct FolderAssignment: Codable { let percorso: String; let modo: String?; let macro: String; let mini: String }
    struct SimilarEntry: Codable { let file: [String]; let tieni: String?; let motivo: String? }
    struct Inventory: Codable {
        let versione: Int
        var modalita: String? = nil
        let cartella: String
        let percorso: String
        var destinazione: String? = nil
        let creato: String
        let istruzioni: String
        var argomentiEsistenti: [String: [String]]? = nil
        let file: [InventoryFile]
        var similiLocali: [SimilarEntry]? = nil
        var cartelle: [FolderEntry]? = nil
        var rinomina: Bool? = nil
        var regolaNomi: String? = nil
        var regole: [String]? = nil
        /// L'elenco è stato tagliato: la cartella ha più file di quelli elencati.
        var troncato: Bool? = nil
        /// Le sottocartelle sotto mini (anni, mesi…) restano com'erano, salvo "sottocartella" nella proposta.
        var mantieniSottocartelle: Bool? = nil
    }
    struct Assignment: Codable {
        let nome: String?; let percorso: String?; let macro: String; let mini: String
        var descrizione: String? = nil; var ente: String? = nil; var data: String? = nil; var dopo: String? = nil
        /// Facoltativo: cartelle sotto mini (es. "2008/05_mag"). "" = direttamente in mini.
        var sottocartella: String? = nil
    }
    struct Proposal: Codable { let versione: Int?; let cartella: String?; let assegnazioni: [Assignment]; let simili: [SimilarEntry]?; let cartelle: [FolderAssignment]?
        var mantieniSottocartelle: Bool? = nil
        /// 1.10: il percorso completo della cartella (copiato dal "percorso" dell'inventario), per riconoscere
        /// una proposta scritta per un'altra cartella con lo stesso nome (es. due «Pagamenti»).
        var percorso: String? = nil }
    /// Solo l'intestazione dell'inventario: a quale cartella si riferisce.
    struct InventoryHeader: Codable { let percorso: String }

    /// La cartella per cui Claude ha scritto davvero la proposta, se NON è quella aperta ora (1.10).
    /// Si guarda il "percorso" della proposta; se manca, quello dell'ultimo inventario esportato,
    /// ma solo se i file della proposta si trovano là e non qui.
    static func otherFolder(proposal url: URL, inventory: URL, here: String) -> URL? {
        guard let data = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(Proposal.self, from: data) else { return nil }
        let fm = FileManager.default
        func std(_ s: String) -> String { nfc(URL(fileURLWithPath: s).standardizedFileURL.path) }
        let herePath = std(here)
        var candidate = p.percorso.flatMap { $0.hasPrefix("/") ? $0 : nil }
        let explicit = candidate != nil
        if candidate == nil, let d = try? Data(contentsOf: inventory), let h = try? JSONDecoder().decode(InventoryHeader.self, from: d) {
            candidate = h.percorso
        }
        guard let c = candidate else { return nil }
        let there = std(c)
        var isDir: ObjCBool = false
        guard there != herePath, fm.fileExists(atPath: there, isDirectory: &isDir), isDir.boolValue else { return nil }
        if !explicit {
            let names = p.assegnazioni.prefix(60).compactMap { $0.percorso ?? $0.nome }
            let inThere = names.filter { fm.fileExists(atPath: there + "/" + $0) }.count
            let inHere = names.filter { fm.fileExists(atPath: herePath + "/" + $0) }.count
            guard inThere > inHere else { return nil }
        }
        return URL(fileURLWithPath: there)
    }

    /// La proposta indica file nelle sottocartelle («Sub/x.pdf»)?
    static func proposalUsesSubfolders(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(Proposal.self, from: data) else { return false }
        return p.assegnazioni.contains { ($0.percorso ?? "").contains("/") }
    }

    static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// Scrive l'inventario (e il file di istruzioni). Restituisce l'URL o un errore leggibile.
    static func export(files: [OrgFile], folderChoice: OrgFolder, withExcerpt: Bool,
                       similar: [SimilarGroup] = [], dirs: [OrgDir] = []) -> Result<URL, HandoffError> {
        export(files: files, target: .preset(folderChoice), withExcerpt: withExcerpt, similar: similar, dirs: dirs)
    }

    static func export(files: [OrgFile], target: HandoffTarget, withExcerpt: Bool, similar: [SimilarGroup] = [],
                       dirs: [OrgDir] = [], rename: Bool = false, rules: [OrgRule] = [],
                       truncated: Bool = false, keepSub: Bool = false,
                       progress: ((Int, Int) -> Void)? = nil) -> Result<URL, HandoffError> {
        let fm = FileManager.default
        let unified = target.unified
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try (instructions + NamingPrefs.shared.names(.organize).cartelle.chatNote).write(to: folder.appendingPathComponent("LEGGIMI-per-Claude.txt"), atomically: true, encoding: .utf8)
            let iso = ISO8601DateFormatter()
            let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
            // I file delle cartelle che si possono solo spostare intere non si elencano uno per uno.
            let wholeOnly = Set(dirs.filter { !$0.splittable }.map { $0.id })
            let listed = files.filter { f in f.dirID.map { !wholeOnly.contains($0) } ?? true }
            let excerpts = withExcerpt ? Organizer.excerpts(listed.map { ($0.url, nil) }, ocr: true, progress: progress) : []
            var inv = Inventory(
                versione: target.byPath ? 2 : 1, cartella: target.name, percorso: target.path,
                creato: iso.string(from: Date()),
                istruzioni: "Scrivi \(target.proposalURL.lastPathComponent) in questa stessa cartella, nel formato descritto in LEGGIMI-per-Claude.txt.",
                file: listed.enumerated().map { k, f in
                    InventoryFile(percorso: target.byPath ? f.display : nil, nome: f.name, tipo: f.kind, dimensione: f.size,
                                  modificato: f.modified.map { $0.formatted(.iso8601.year().month()) },
                                  estratto: withExcerpt ? excerpts[k] : nil,
                                  propostaLocale: "\(f.macro) / \(f.mini)",
                                  nomeLocale: rename && f.ren != nil ? f.targetName : nil,
                                  regola: f.rule,
                                  sottocartella: f.sub.isEmpty ? nil : f.sub)
                })
            if truncated { inv.troncato = true }
            if keepSub && files.contains(where: { !$0.sub.isEmpty }) { inv.mantieniSottocartelle = true }
            inv.destinazione = target.destination.path
            inv.argomentiEsistenti = target.existingTopics
            if !target.unified && target.byPath { inv.modalita = "cartella-scelta" }
            if rename {
                inv.rinomina = true
                inv.regolaNomi = "[Ente] AAAA-MM Descrizione dopo.ext (senza ente niente parentesi; senza data niente data; descrizione 1-2 parole)"
            }
            let active = rules.filter { $0.attiva }
            if !active.isEmpty { inv.regole = active.map { $0.summary } }
            if unified {
                inv.modalita = "archivio-unico"
                inv.cartelle = dirs.filter { !$0.tooBig }.map { d in
                    FolderEntry(percorso: d.rel, numeroFile: d.fileCount, dimensione: d.size, sottocartelle: d.subdirs,
                                esempi: d.samples, smistabile: d.splittable,
                                propostaLocale: d.mode == .split ? "smista (i file seguono le assegnazioni)" : "intera → \(d.macro) / \(d.mini)")
                }
                inv.similiLocali = similar.map { g in
                    SimilarEntry(file: g.members.compactMap { byID[$0]?.display },
                                 tieni: g.keep.flatMap { byID[$0]?.display }, motivo: g.reason)
                }
            }
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let url = target.inventoryURL
            try enc.encode(inv).write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(HandoffError(error.localizedDescription))
        }
    }

    struct ImportResult { var applied = 0; var unknown: [String] = []; var notCovered = 0; var similarGroups = 0; var dirs = 0; var renamed = 0 }

    /// Legge e controlla la proposta. Si accettano solo file presenti nell'elenco attuale
    /// (per percorso nell'archivio unico, per nome nelle singole cartelle; confronto in Unicode NFC);
    /// gli argomenti vengono ripuliti (niente percorsi, niente "..").
    static func importProposal(from url: URL, into files: inout [OrgFile], similar: inout [SimilarGroup],
                               dirs: inout [OrgDir], folderChoice: OrgFolder) -> Result<ImportResult, HandoffError> {
        importProposal(from: url, into: &files, similar: &similar, dirs: &dirs, target: .preset(folderChoice))
    }

    static func importProposal(from url: URL, into files: inout [OrgFile], similar: inout [SimilarGroup],
                               dirs: inout [OrgDir], target: HandoffTarget, keepSub: Bool = false) -> Result<ImportResult, HandoffError> {
        let unified = target.unified
        guard let data = try? Data(contentsOf: url) else {
            return .failure(HandoffError("Non trovo la proposta di Claude (\(url.lastPathComponent)). Chiedi a Claude di scriverla nella cartella PuliziaMac/organizza."))
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            return .failure(HandoffError("La proposta non è nel formato giusto. Chiedi a Claude di rispettare docs/organizza-formato.md."))
        }
        if let c = p.cartella, OrgRules.fold(c) != OrgRules.fold(target.name),
           !(unified && c.lowercased() == "archivio-unico"), !(target.slug == "cartella" && (c == target.path || c.lowercased() == "cartella")) {
            return .failure(HandoffError("La proposta è per la cartella «\(c)», non per «\(target.name)»."))
        }
        let topics = target.existingTopics
        var r = ImportResult()
        var byPath: [String: Int] = [:]
        var byName: [String: [Int]] = [:]
        for (i, f) in files.enumerated() {
            byPath[nfc(f.display)] = i
            byName[nfc(f.name), default: []].append(i)
        }
        func find(percorso: String?, nome: String?) -> Int? {
            if let pth = percorso, let i = byPath[nfc(pth)] { return i }
            if let n = nome, let list = byName[nfc(n)], list.count == 1 { return list[0] }
            return nil
        }
        var seen = Set<Int>()
        for a in p.assegnazioni {
            guard let i = find(percorso: a.percorso, nome: a.nome) else { r.unknown.append(a.percorso ?? a.nome ?? "?"); continue }
            var macro = Organizer.cleanTopic(a.macro, fallback: "Da smistare")
            // Mini vuoto = il file va direttamente nella macro (es. «Atleti/2024», senza un altro «Atleti» o «Vari» dentro).
            var mini = a.mini.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : Organizer.cleanTopic(a.mini, fallback: "Vari")
            (macro, mini) = Archive.matchExisting(macro, mini, topics)
            // Un file che hai spostato a mano resta dove l'hai messo.
            if !files[i].manual {
                if let sc = a.sottocartella {
                    files[i].sub = Organizer.cleanSub(sc)
                } else if p.mantieniSottocartelle == false {
                    // Claude ha chiesto di mettere i file direttamente in macro/mini, senza le vecchie sottocartelle.
                    files[i].sub = ""
                } else if !keepSub && (files[i].macro != macro || files[i].mini != mini) {
                    files[i].sub = ""
                } else if keepSub && files[i].sub.isEmpty {
                    // «2009/x.pdf» → «Sky TV/2009/x.pdf»: le cartelle anno in cui sta già il file restano sotto il nuovo argomento.
                    files[i].sub = Organizer.yearTail(files[i].rel)
                }
                files[i].macro = macro
                files[i].mini = mini
                files[i].byClaude = true
            }
            seen.insert(i)
            // Riordino + Rinomina: il nome nuovo proposto da Claude.
            if a.descrizione != nil || a.ente != nil || a.data != nil || a.dopo != nil, !files[i].nameEdited,
               var parts = files[i].ren ?? Self.emptyParts(for: files[i]) {
                if let d = a.descrizione.map(Renamer.clean), !d.isEmpty { parts.desc = d }
                if let e = a.ente { parts.ente = Renamer.clean(e) }
                if let d = a.dopo { parts.dopo = Renamer.clean(d) }
                if Renamer.wantsNoDate(a.data) { parts.date = nil }
                else if let d = Renamer.parseDay(a.data) { parts.date = d }
                files[i].ren = parts
                files[i].refreshName(enabled: true)
                r.renamed += 1
            }
        }
        r.applied = seen.count
        let wholeOnly = Set(dirs.filter { !$0.splittable }.map { $0.id })
        r.notCovered = files.indices.filter { i in !seen.contains(i) && (files[i].dirID.map { !wholeOnly.contains($0) } ?? true) }.count

        // Cartelle esistenti: smistarle file per file o spostarle intere.
        if unified, let folders = p.cartelle {
            for a in folders {
                guard let di = dirs.firstIndex(where: { nfc($0.rel) == nfc(a.percorso) }), !dirs[di].tooBig else {
                    r.unknown.append(a.percorso); continue
                }
                let wantSplit = (a.modo ?? "intera").lowercased().hasPrefix("smist")
                dirs[di].mode = wantSplit && dirs[di].splittable ? .split : .whole
                let m = Organizer.cleanTopic(a.macro, fallback: "Da smistare")
                let n = Organizer.cleanTopic(a.mini, fallback: Archive.cleanName(dirs[di].name))
                (dirs[di].macro, dirs[di].mini) = Archive.matchExisting(m, n, topics)
                dirs[di].byClaude = true
                r.dirs += 1
            }
        }

        // Gruppi di file simili proposti da Claude: sostituiscono quelli locali con gli stessi file.
        if let groups = p.simili, !groups.isEmpty {
            var claudeGroups: [SimilarGroup] = []
            var used = Set<Int>()
            for g in groups {
                let ids = g.file.compactMap { find(percorso: $0, nome: $0) }.map { files[$0].id }.filter { !used.contains($0) }
                let unique = Array(NSOrderedSet(array: ids)) as? [Int] ?? ids
                guard unique.count > 1 else { continue }
                used.formUnion(unique)
                let keep = g.tieni.flatMap { find(percorso: $0, nome: $0) }.map { files[$0].id }
                claudeGroups.append(SimilarGroup(id: 0, members: unique, keep: keep.flatMap { unique.contains($0) ? $0 : nil },
                                                 reason: String(((g.motivo ?? "").isEmpty ? "File simili" : g.motivo!).prefix(120)),
                                                 byClaude: true))
            }
            let kept = similar.filter { Set($0.members).isDisjoint(with: used) }
            similar = claudeGroups + kept
            for i in similar.indices {
                similar[i] = SimilarGroup(id: i, members: similar[i].members, keep: similar[i].keep,
                                          reason: similar[i].reason, byClaude: similar[i].byClaude)
            }
            r.similarGroups = claudeGroups.count
        }
        return .success(r)
    }

    /// Parti vuote del nome (Claude le riempie); nil per i file da non rinominare.
    static func emptyParts(for f: OrgFile) -> RenParts? {
        var ext = Renamer.realExt(f.url)
        if ext.isEmpty {
            guard let sniffed = Renamer.sniffExtension(f.url) else { return nil }
            ext = sniffed
        }
        if ["Codice", "Font", "Installer"].contains(Organizer.kindName(ext)) { return nil }
        let date = Renamer.parse(stem: Renamer.stem(f.url)).date ?? f.modified
        return RenParts(desc: "", ente: "", date: date, dopo: "", ext: ext)
    }
}
