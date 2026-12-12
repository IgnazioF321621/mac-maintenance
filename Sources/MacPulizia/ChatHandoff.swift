import Foundation

/// Scambio di file con Claude in chat (usando l'abbonamento, senza chiave API).
/// 1. L'app scrive  ~/PuliziaMac/organizza/inventario-<cartella>.json
/// 2. Claude legge l'inventario e scrive  ~/PuliziaMac/organizza/proposta-<cartella>.json
/// 3. L'app importa la proposta, la controlla e la mostra in anteprima.
/// Il formato è descritto in docs/organizza-formato.md.
struct HandoffError: Error { let text: String; init(_ t: String) { text = t } }

enum ChatHandoff {
    static var folder: URL { Safety.home.appendingPathComponent("PuliziaMac/organizza", isDirectory: true) }

    static func slug(_ f: OrgFolder) -> String {
        switch f { case .downloads: return "download"; case .desktop: return "scrivania"; case .documents: return "documenti"; case .all: return "tutte" }
    }
    static func inventoryURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("inventario-\(slug(f)).json") }
    static func proposalURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("proposta-\(slug(f)).json") }

    static let instructions = """
    ISTRUZIONI PER CLAUDE
    Questa cartella serve a Pulizia Mac per farsi aiutare da Claude a riordinare i file.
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

    UNA SOLA CARTELLA (inventario-download.json ecc., "versione": 1)
    { "versione": 1, "cartella": "Download", "assegnazioni": [ { "nome": "<nome esatto>", "macro": "Lavoro", "mini": "Clienti Rossi" } ] }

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
    }
    struct Assignment: Codable { let nome: String?; let percorso: String?; let macro: String; let mini: String }
    struct Proposal: Codable { let versione: Int?; let cartella: String?; let assegnazioni: [Assignment]; let simili: [SimilarEntry]?; let cartelle: [FolderAssignment]? }

    static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// Scrive l'inventario (e il file di istruzioni). Restituisce l'URL o un errore leggibile.
    static func export(files: [OrgFile], folderChoice: OrgFolder, withExcerpt: Bool,
                       similar: [SimilarGroup] = [], dirs: [OrgDir] = []) -> Result<URL, HandoffError> {
        let fm = FileManager.default
        let unified = folderChoice == .all
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try instructions.write(to: folder.appendingPathComponent("LEGGIMI-per-Claude.txt"), atomically: true, encoding: .utf8)
            let iso = ISO8601DateFormatter()
            let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
            // I file delle cartelle che si possono solo spostare intere non si elencano uno per uno.
            let wholeOnly = Set(dirs.filter { !$0.splittable }.map { $0.id })
            let listed = files.filter { f in f.dirID.map { !wholeOnly.contains($0) } ?? true }
            var inv = Inventory(
                versione: unified ? 2 : 1, cartella: folderChoice.rawValue, percorso: folderChoice.url.path,
                creato: iso.string(from: Date()),
                istruzioni: "Scrivi \(proposalURL(folderChoice).lastPathComponent) in questa stessa cartella, nel formato descritto in LEGGIMI-per-Claude.txt.",
                file: listed.map { f in
                    InventoryFile(percorso: unified ? f.display : nil, nome: f.name, tipo: f.kind, dimensione: f.size,
                                  modificato: f.modified.map { $0.formatted(.iso8601.year().month()) },
                                  estratto: withExcerpt ? Organizer.excerpt(for: f.url) : nil,
                                  propostaLocale: "\(f.macro) / \(f.mini)")
                })
            if unified {
                inv.modalita = "archivio-unico"
                inv.destinazione = Archive.destination.path
                inv.argomentiEsistenti = Archive.existingTopics()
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
            let url = inventoryURL(folderChoice)
            try enc.encode(inv).write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(HandoffError(error.localizedDescription))
        }
    }

    struct ImportResult { var applied = 0; var unknown: [String] = []; var notCovered = 0; var similarGroups = 0; var dirs = 0 }

    /// Legge e controlla la proposta. Si accettano solo file presenti nell'elenco attuale
    /// (per percorso nell'archivio unico, per nome nelle singole cartelle; confronto in Unicode NFC);
    /// gli argomenti vengono ripuliti (niente percorsi, niente "..").
    static func importProposal(from url: URL, into files: inout [OrgFile], similar: inout [SimilarGroup],
                               dirs: inout [OrgDir], folderChoice: OrgFolder) -> Result<ImportResult, HandoffError> {
        guard let data = try? Data(contentsOf: url) else {
            return .failure(HandoffError("Non trovo la proposta di Claude (\(url.lastPathComponent)). Chiedi a Claude di scriverla nella cartella PuliziaMac/organizza."))
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            return .failure(HandoffError("La proposta non è nel formato giusto. Chiedi a Claude di rispettare docs/organizza-formato.md."))
        }
        if let c = p.cartella, c.lowercased() != folderChoice.rawValue.lowercased(),
           !(folderChoice == .all && c.lowercased() == "archivio-unico") {
            return .failure(HandoffError("La proposta è per la cartella «\(c)», non per «\(folderChoice.rawValue)»."))
        }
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
            var mini = Organizer.cleanTopic(a.mini, fallback: "Vari")
            if folderChoice == .all { (macro, mini) = Archive.matchExisting(macro, mini, Archive.existingTopics()) }
            files[i].macro = macro
            files[i].mini = mini
            files[i].byClaude = true
            seen.insert(i)
        }
        r.applied = seen.count
        let wholeOnly = Set(dirs.filter { !$0.splittable }.map { $0.id })
        r.notCovered = files.indices.filter { i in !seen.contains(i) && (files[i].dirID.map { !wholeOnly.contains($0) } ?? true) }.count

        // Cartelle esistenti: smistarle file per file o spostarle intere.
        if folderChoice == .all, let folders = p.cartelle {
            let topics = Archive.existingTopics()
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
}
