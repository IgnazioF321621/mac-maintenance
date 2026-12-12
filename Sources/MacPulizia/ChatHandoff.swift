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
        switch f { case .downloads: return "download"; case .desktop: return "scrivania"; case .documents: return "documenti" }
    }
    static func inventoryURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("inventario-\(slug(f)).json") }
    static func proposalURL(_ f: OrgFolder) -> URL { folder.appendingPathComponent("proposta-\(slug(f)).json") }

    static let instructions = """
    ISTRUZIONI PER CLAUDE
    Questa cartella serve a Pulizia Mac per farsi aiutare da Claude a riordinare i file.
    Per ogni file inventario-<cartella>.json scrivi accanto un file proposta-<cartella>.json
    con questo formato (vedi anche docs/organizza-formato.md nel repository mac-maintenance):

    {
      "versione": 1,
      "cartella": "<uguale al campo cartella dell'inventario>",
      "assegnazioni": [
        { "nome": "<nome esatto del file, come nell'inventario>", "macro": "Lavoro", "mini": "Clienti Rossi" }
      ]
    }

    Regole: nomi di argomento brevi in italiano (max 3 parole, senza / e :), al massimo 10 macro in tutto,
    file poco chiari in "Da smistare" / "Vari". Non spostare file: li sposta l'app dopo l'approvazione.
    """

    struct InventoryFile: Codable {
        let nome: String
        let tipo: String
        let dimensione: Int64
        let modificato: String?
        let estratto: String?
        let propostaLocale: String
    }
    struct Inventory: Codable {
        let versione: Int
        let cartella: String
        let percorso: String
        let creato: String
        let istruzioni: String
        let file: [InventoryFile]
    }
    struct Assignment: Codable { let nome: String; let macro: String; let mini: String }
    struct Proposal: Codable { let versione: Int?; let cartella: String?; let assegnazioni: [Assignment] }

    /// Scrive l'inventario (e il file di istruzioni). Restituisce l'URL o un errore leggibile.
    static func export(files: [OrgFile], folderChoice: OrgFolder, withExcerpt: Bool) -> Result<URL, HandoffError> {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try instructions.write(to: folder.appendingPathComponent("LEGGIMI-per-Claude.txt"), atomically: true, encoding: .utf8)
            let iso = ISO8601DateFormatter()
            let inv = Inventory(
                versione: 1, cartella: folderChoice.rawValue, percorso: folderChoice.url.path,
                creato: iso.string(from: Date()),
                istruzioni: "Scrivi \(proposalURL(folderChoice).lastPathComponent) in questa stessa cartella, nel formato descritto in LEGGIMI-per-Claude.txt.",
                file: files.map { f in
                    InventoryFile(nome: f.name, tipo: f.kind, dimensione: f.size,
                                  modificato: f.modified.map { $0.formatted(.iso8601.year().month()) },
                                  estratto: withExcerpt ? Organizer.excerpt(for: f.url) : nil,
                                  propostaLocale: "\(f.macro) / \(f.mini)")
                })
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let url = inventoryURL(folderChoice)
            try enc.encode(inv).write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(HandoffError(error.localizedDescription))
        }
    }

    struct ImportResult { var applied = 0; var unknown: [String] = []; var notCovered = 0 }

    /// Legge e controlla la proposta. Si accettano solo nomi di file presenti nell'elenco attuale;
    /// gli argomenti vengono ripuliti (niente percorsi, niente "..").
    static func importProposal(from url: URL, into files: inout [OrgFile], folderChoice: OrgFolder) -> Result<ImportResult, HandoffError> {
        guard let data = try? Data(contentsOf: url) else {
            return .failure(HandoffError("Non trovo la proposta di Claude (\(url.lastPathComponent)). Chiedi a Claude di scriverla nella cartella PuliziaMac/organizza."))
        }
        guard let p = try? JSONDecoder().decode(Proposal.self, from: data) else {
            return .failure(HandoffError("La proposta non è nel formato giusto. Chiedi a Claude di rispettare docs/organizza-formato.md."))
        }
        if let c = p.cartella, c.lowercased() != folderChoice.rawValue.lowercased() {
            return .failure(HandoffError("La proposta è per la cartella «\(c)», non per «\(folderChoice.rawValue)»."))
        }
        var r = ImportResult()
        var byName: [String: Int] = [:]
        for (i, f) in files.enumerated() { byName[f.name] = i }
        var seen = Set<Int>()
        for a in p.assegnazioni {
            guard let i = byName[a.nome] else { r.unknown.append(a.nome); continue }
            files[i].macro = Organizer.cleanTopic(a.macro, fallback: "Da smistare")
            files[i].mini = Organizer.cleanTopic(a.mini, fallback: "Vari")
            files[i].byClaude = true
            seen.insert(i)
        }
        r.applied = seen.count
        r.notCovered = files.count - seen.count
        return .success(r)
    }
}
