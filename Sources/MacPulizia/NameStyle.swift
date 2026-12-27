import Foundation

/// Come si compongono i nomi nuovi. Ognuno sceglie il suo stile (primo avvio o Impostazioni);
/// senza scelta vale quello di Ignazio (2026-12-23): «[Ente] AAAA-MM Descrizione [dopo]».
/// Con quello stile lettura e scrittura dei nomi sono identiche alle versioni precedenti.
struct NameStyle: Codable, Equatable {
    enum Piece: String, Codable, CaseIterable, Identifiable {
        case ente, data, descrizione
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ente: return "Chi"
            case .data: return "Data"
            case .descrizione: return "Descrizione"
            }
        }
    }
    enum DateFormat: String, Codable, CaseIterable, Identifiable {
        case mese, giorno, anno
        var id: String { rawValue }
        var label: String {
            switch self {
            case .mese: return "2026-03"
            case .giorno: return "2026-03-15"
            case .anno: return "2026"
            }
        }
    }
    enum DateWhen: String, Codable, CaseIterable, Identifiable {
        case sempre, documenti, mai
        var id: String { rawValue }
        var label: String {
            switch self {
            case .sempre: return "Sempre"
            case .documenti: return "Solo bollette e documenti"
            case .mai: return "Mai"
            }
        }
    }

    var ordine: [Piece] = [.ente, .data, .descrizione]
    var parentesi = true
    var formatoData: DateFormat = .mese
    var quandoData: DateWhen = .sempre

    static let enteFirst = NameStyle()
    static let dataPrima = NameStyle(ordine: [.data, .ente, .descrizione], parentesi: false)
    static let descrizionePrima = NameStyle(ordine: [.descrizione, .ente, .data], parentesi: false)
    static let semplice = NameStyle(ordine: [.descrizione, .ente, .data], parentesi: false, quandoData: .mai)

    struct Preset: Identifiable { let name: String; let style: NameStyle; var id: String { name } }
    static let presets: [Preset] = [
        Preset(name: "Chi davanti", style: .enteFirst), Preset(name: "Data davanti", style: .dataPrima),
        Preset(name: "Descrizione davanti", style: .descrizionePrima), Preset(name: "Semplice", style: .semplice),
    ]

    /// Lo stile di partenza. Ogni sezione può averne uno suo: `NameStyle.of(_:)`.
    static var current: NameStyle { NamingPrefs.shared.style }

    var isOriginal: Bool { self == .enteFirst }
    /// Uno stile letto dal disco deve avere i tre pezzi, una volta sola.
    var isValid: Bool { ordine.count == 3 && Set(ordine).count == 3 }

    /// «[Ente] AAAA-MM Descrizione», per i suggerimenti.
    var pattern: String {
        ordine.compactMap { p -> String? in
            switch p {
            case .ente: return parentesi ? "[Ente]" : "Ente"
            case .data:
                if quandoData == .mai { return nil }
                switch formatoData {
                case .mese: return "AAAA-MM"
                case .giorno: return "AAAA-MM-GG"
                case .anno: return "AAAA"
                }
            case .descrizione: return "Descrizione"
            }
        }.joined(separator: " ")
    }

    var example: String { compose(Self.sampleBill) }
    static var sampleBill: RenParts { sample("Bolletta luce", "Enel", 15, "pdf") }
    static func sample(_ desc: String, _ ente: String, _ day: Int, _ ext: String) -> RenParts {
        RenParts(desc: desc, ente: ente, date: Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: day)), dopo: "", ext: ext)
    }

    // MARK: Scrivere un nome

    /// La data si scrive in questo tipo di file?
    func showsDate(ext: String) -> Bool {
        switch quandoData {
        case .sempre: return true
        case .mai: return false
        case .documenti: return ["Documenti", "Fogli di calcolo", "Presentazioni"].contains(Organizer.kindName(ext))
        }
    }

    /// Mai più precisa di quanto si sa: da «2026-03» non nasce «2026-03-01».
    private func dateText(_ p: RenParts) -> String {
        guard let d = p.date, showsDate(ext: p.ext) else { return "" }
        if formatoData == .anno || p.precisione == .anno { return Renamer.yearFormat.string(from: d) }
        if formatoData == .giorno && p.precisione != .mese { return Renamer.dayFormat.string(from: d) }
        return Renamer.monthFormat.string(from: d)
    }

    func compose(_ p: RenParts) -> String {
        let ente = Renamer.clean(p.ente)
        let desc = Renamer.clean(p.desc).isEmpty ? Renamer.kindWord(p.ext) : Renamer.clean(p.desc)
        var words = ordine.map { piece -> String in
            switch piece {
            case .ente: return ente.isEmpty ? "" : (parentesi ? "[\(ente)]" : ente)
            case .data: return dateText(p)
            case .descrizione: return desc
            }
        }
        words.append(Renamer.clean(p.dopo))
        let stem = words.filter { !$0.isEmpty }.joined(separator: " ")
        return p.ext.isEmpty ? stem : "\(stem).\(p.ext)"
    }

    // MARK: Rileggere un nome

    struct Split: Equatable {
        var ente: String?
        var date: Date?
        var precisione: DateFormat?
        var rest: String
        var after: String
    }

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    /// «… 2026-03 2»: il numero dopo la data è quello dei nomi uguali.
    private static let numberAfterDate = re(#"^(.*(?<!\d)(?:19|20)\d{2}(?:-\d{2}){0,2})\s(\d{1,3})$"#)
    private static let isoDate = re(#"(?<!\d)((?:19|20)\d{2})-(0[1-9]|1[0-2])(?:-(0[1-9]|[12]\d|3[01]))?(?![\d-])"#)
    private static let clockAfter = re(#"^\s*(at|alle|ore)?\s*\d{1,2}[.:]\d{2}"#)
    private static let firstOfMonth = re(#"(?<!\d)(?:(?:19|20)\d{2}[-_. ]?\d{2}[-_. ]?01|0?1[-_. ]\d{1,2}[-_. ](?:(?:19|20)\d{2}|\d{2}))(?!\d)"#)
    private static let yearFirst = re(#"^((?:19|20)\d{2})\s+(\D.*)$"#)
    private static let yearLast = re(#"^(.*\D)\s((?:19|20)\d{2})$"#)
    private static let yearMiddle = re(#"^(.*\D)\s((?:19|20)\d{2})\s(\D.*)$"#)
    private static let bracketFirst = re(#"^\[([^\[\]]+)\]\s*(.*)$"#)
    private static let bracketLast = re(#"^(.*?)\s*\[([^\[\]]+)\](?:\s(\d{1,3}))?$"#)
    private static let numberLast = re(#"^(.*\S)\s(\d{1,3})$"#)

    /// I gruppi della prima corrispondenza ("" se un gruppo manca); nil se non corrisponde.
    private static func groups(_ r: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = r.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    /// Divide un nome in chi, data e descrizione, anche se è già stato scritto con questo o con un altro stile:
    /// così un file sistemato resta com'è e cambiando stile si converte.
    /// nil con lo stile originale, che si legge come sempre con `Renamer.parse`.
    func split(stem: String, ext: String) -> Split? {
        guard !isOriginal else { return nil }
        var s = stem.trimmingCharacters(in: .whitespaces)
        var out = Split(rest: "", after: "")
        if let g = Self.groups(Self.numberAfterDate, s) { s = g[1]; out.after = g[2] }

        var before = s, after = ""
        let ns = s as NSString
        let thisYear = Calendar.current.component(.year, from: Date())
        if let m = Self.isoDate.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
           let y = Int(ns.substring(with: m.range(at: 1))), (1990...(thisYear + 1)).contains(y),
           let mo = Int(ns.substring(with: m.range(at: 2))),
           Self.groups(Self.clockAfter, ns.substring(from: NSMaxRange(m.range))) == nil {
            let day = m.range(at: 3).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: 3)))
            if let d = Calendar.current.date(from: DateComponents(year: y, month: mo, day: day ?? 1)),
               Calendar.current.component(.month, from: d) == mo {
                out.date = d
                out.precisione = day == nil ? .mese : .giorno
                before = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
                after = ns.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces)
            }
        }
        if out.date == nil {
            let p = Renamer.parse(stem: s)
            if let d = p.date {
                out.date = d
                let first = Calendar.current.component(.day, from: d) == 1
                out.precisione = first && Self.groups(Self.firstOfMonth, s) == nil ? .mese : .giorno
                before = p.rest.trimmingCharacters(in: .whitespaces)
                after = p.after
            } else if showsDate(ext: ext) {
                // Solo l'anno («Calendario 2025»): conta come data se poi si riscrive, altrimenti resta nel nome.
                var year: Int?, rest = ""
                if let g = Self.groups(Self.yearFirst, s) { year = Int(g[1]); rest = g[2] }
                else if let g = Self.groups(Self.yearLast, s) { year = Int(g[2]); rest = g[1] }
                else if formatoData == .anno, ordine[1] == .data, let g = Self.groups(Self.yearMiddle, s) { year = Int(g[2]); rest = g[1] + " " + g[3] }
                if let y = year, (1990...(thisYear + 1)).contains(y) {
                    out.date = Calendar.current.date(from: DateComponents(year: y, month: 1, day: 1))
                    out.precisione = .anno
                    before = rest
                }
            }
        }

        // Quello che segue la data è la coda («saldo») solo se in questo stile la data è l'ultimo pezzo.
        let enti = NamingPrefs.shared.enti
        var core: String
        if ordine.last == .data && !before.isEmpty && !enti.isEnte(before) {
            core = before
            out.after = [after, out.after].filter { !$0.isEmpty }.joined(separator: " ")
        } else {
            core = [before, after].filter { !$0.isEmpty }.joined(separator: " ")
        }

        // Chi: tra parentesi, oppure un nome conosciuto all'inizio o alla fine. Prima dove lo mette questo stile.
        let enteFirst = ordine.firstIndex(of: .ente)! < ordine.firstIndex(of: .descrizione)!
        for atStart in [enteFirst, !enteFirst] where out.ente == nil {
            if atStart {
                if let g = Self.groups(Self.bracketFirst, core), enti.plausible(g[1]) { out.ente = Renamer.clean(g[1]); core = g[2] }
                else if let f = enti.prefix(of: core) { out.ente = f.ente; core = f.rest }
            } else {
                if let g = Self.groups(Self.bracketLast, core), enti.plausible(g[2]) {
                    out.ente = Renamer.clean(g[2]); core = g[1]
                    if !g[3].isEmpty { out.after = g[3] }
                } else {
                    var body = core, n = ""
                    var hit = enti.suffix(of: body)
                    if hit == nil, let g = Self.groups(Self.numberLast, core) { body = g[1]; n = g[2]; hit = enti.suffix(of: body) }
                    if let hit { out.ente = hit.ente; core = hit.rest; if !n.isEmpty { out.after = n } }
                }
            }
        }
        out.rest = core
        return out
    }
}

/// I nomi di enti e persone conosciuti: quelli dell'app più quelli che hai scritto tu.
struct EnteList {
    private let items: [(name: String, key: String)]   // dal più lungo
    private let keys: Set<String>

    init(learned: [String]) {
        var seen = Set<String>()
        items = (learned + Renamer.knownEntities).compactMap { e in
            let k = OrgRules.fold(e)
            return seen.insert(k).inserted ? (e, k) : nil
        }.sorted { $0.key.count > $1.key.count }
        keys = seen
    }

    func isEnte(_ s: String) -> Bool { keys.contains(OrgRules.fold(s)) }

    /// Tra parentesi quadre ci può essere anche altro («[1920x1080]», codici dei video): con cifre vale solo se è conosciuto.
    func plausible(_ s: String) -> Bool { isEnte(s) || !s.contains { $0.isNumber } }

    /// Le sigle corte (TIM, ACI) valgono solo in maiuscolo.
    private func sameCase(_ item: (name: String, key: String), _ text: Substring) -> Bool {
        !(item.name.count <= 3 && item.name == item.name.uppercased()) || String(text) == item.name
    }

    func prefix(of s: String) -> (ente: String, rest: String)? {
        let folded = OrgRules.fold(s)
        for i in items where folded.hasPrefix(i.key) && s.count >= i.name.count {
            let head = s.prefix(i.name.count), tail = s.dropFirst(i.name.count)
            guard OrgRules.fold(String(head)) == i.key, tail.first.map({ $0 == " " }) ?? true, sameCase(i, head) else { continue }
            return (i.name, tail.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    func suffix(of s: String) -> (ente: String, rest: String)? {
        let folded = OrgRules.fold(s)
        for i in items where folded.hasSuffix(i.key) && s.count >= i.name.count {
            let tail = s.suffix(i.name.count), head = s.dropLast(i.name.count)
            guard OrgRules.fold(String(tail)) == i.key, head.last.map({ $0 == " " }) ?? true, sameCase(i, tail) else { continue }
            return (i.name, head.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
