import Foundation

// Sezione «Mail» (2.1): i dati e le regole, senza interfaccia e senza toccare nulla.

/// A cosa serve una casella (cartella) di Mail. Solo posta in arrivo, archivio e cartelle tue si possono riordinare.
enum MailBoxKind: String, Codable {
    case inbox, archive, user, sent, drafts, junk, trash
    /// «Importanti» e «Speciali» di Gmail e i residui «[…]»: viste, non cartelle. Non contano né come posto né come destinazione.
    case view

    var isSystem: Bool { self == .sent || self == .drafts || self == .junk || self == .trash || self == .view }

    private static let names: [(MailBoxKind, Set<String>)] = [
        (.sent, ["sent", "sent messages", "sent mail", "sent items", "inviata", "inviati", "posta inviata", "messaggi inviati"]),
        (.drafts, ["drafts", "bozze", "outbox", "in uscita", "posta in uscita", "send later", "programmati", "scheduled"]),
        (.junk, ["junk", "spam", "junk e-mail", "junk email", "indesiderata", "indesiderati", "posta indesiderata", "unwanted"]),
        (.trash, ["trash", "deleted messages", "deleted items", "bin", "cestino", "eliminati", "messaggi eliminati", "posta eliminata"]),
        (.archive, ["archive", "all mail", "tutti i messaggi"]),
    ]

    static func of(path: String) -> MailBoxKind {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let first = parts.first, let last = parts.last else { return .user }
        if parts.count == 1 && first == "inbox" { return .inbox }
        // Le caselle di servizio stanno in cima, oppure dentro «[Gmail]»: una tua «Lavoro/Archivio» resta tua.
        let special = first == "[gmail]" || first == "[google mail]"
        guard parts.count == 1 || special || (first == "inbox" && parts.count == 2) else { return .user }
        // «[Mailbox]», «[Gmail]Cestino»: residui di vecchie configurazioni.
        if !special && first.hasPrefix("[") { return .view }
        if let k = names.first(where: { $0.1.contains(last) })?.0 { return k }
        return special ? .view : .user
    }
}

struct MailBox: Identifiable, Equatable {
    let id: Int64
    let account: String
    /// Percorso dentro la casella di posta: «INBOX», «4. FINANZA E FISCO/Banche».
    let path: String
    var kind: MailBoxKind { MailBoxKind.of(path: path) }

    /// «imap://<id account>/Cartella/Sotto» → account e percorso. nil per le caselle «Sul mio Mac» e indirizzi non riconosciuti.
    static func parse(id: Int64, url: String) -> MailBox? {
        guard let scheme = url.range(of: "://") else { return nil }
        let kind = url[..<scheme.lowerBound].lowercased()
        guard kind == "imap" || kind == "ews" || kind == "exchange" else { return nil }
        let rest = url[scheme.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let account = String(rest[..<slash])
        let raw = String(rest[rest.index(after: slash)...])
        let path = (raw.removingPercentEncoding ?? raw).precomposedStringWithCanonicalMapping
        guard !account.isEmpty, !path.isEmpty else { return nil }
        return MailBox(id: id, account: account, path: path)
    }
}

struct MailMsg: Identifiable, Equatable {
    let id: Int64
    var account: String
    /// Dove si trova adesso (con Gmail: l'etichetta più significativa).
    var box: String
    var kind: MailBoxKind
    var address: String
    var name: String
    var subject: String
    var date: Date
    var size: Int64
    var read: Bool
    var flagged: Bool
    /// Porta il collegamento «Annulla iscrizione»: è una newsletter o una pubblicità.
    var bulk: Bool
    /// Tutti i posti in cui compare (Gmail può averne più di uno).
    var places: Set<String> = []
    /// Quando è stata scritta: a differenza di quella di arrivo non cambia passando da una casella a un'altra.
    var sent: Date? = nil
    /// A chi è indirizzata: si legge solo per la posta inviata.
    var to: [String] = []
    /// Il codice che la mail porta con sé (Message-ID), uguale in tutte le sue copie. 0 = Mail non lo dice.
    var code: Int64 = 0

    /// Riconosce la stessa mail anche dopo lo spostamento, quando Mail le dà un numero nuovo.
    var key: String { "\(address)|\(Int64((sent ?? date).timeIntervalSince1970))|\(subject)" }
}

struct MailAccount: Identifiable, Equatable {
    let id: String
    var name: String
    /// I tuoi indirizzi in questa casella: le mail che hai scritto tu non si spostano.
    var addresses: Set<String> = []
    var count = 0
    var bytes: Int64 = 0
}

/// Quale albero di cartelle proporre.
enum MailTree: String, CaseIterable, Codable, Identifiable {
    case mine = "Le mie cartelle", numbered = "Come Documenti", simple = "Semplice"
    var id: String { rawValue }
    var note: String {
        switch self {
        case .mine: return "Solo le cartelle che hai già in questa casella: Neatnik non ne propone di nuove."
        case .numbered: return "Gli stessi nomi e numeri di Documenti, con poche sottocartelle, più 9. NEWSLETTER per la pubblicità."
        case .simple: return "Solo due cartelle, «Documenti» e «Newsletter». Il resto rimane in Posta in arrivo."
        }
    }
}

enum MailScope: String, CaseIterable, Codable, Identifiable {
    case inbox = "Solo Posta in arrivo", inboxArchive = "Posta in arrivo e archivio", all = "Tutta, anche le cartelle che ho già"
    var id: String { rawValue }
    func covers(_ k: MailBoxKind) -> Bool {
        switch self {
        case .inbox: return k == .inbox
        case .inboxArchive: return k == .inbox || k == .archive
        case .all: return !k.isSystem
        }
    }
}

/// «Le mail di questo mittente vanno in questa cartella». Le regole restano salvate: valgono anche per la posta futura.
struct MailRule: Codable, Equatable {
    /// Indirizzo intero («info@enel.it») o dominio («@enel.it»).
    var mittente: String
    /// Se c'è, la regola vale solo quando l'oggetto contiene queste parole.
    var oggetto: String? = nil
    /// «4. FINANZA E FISCO/Utenze»; vuota = la mail resta dov'è.
    var cartella: String

    func matches(address: String, subject: String) -> Bool {
        let m = mittente.lowercased()
        guard !m.isEmpty else { return false }
        if m.hasPrefix("@") {
            guard address.hasSuffix(m) || address.hasSuffix("." + m.dropFirst()) else { return false }
        } else if address != m { return false }
        guard let o = oggetto, !o.isEmpty else { return true }
        return subject.range(of: o, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Vince la regola più precisa: con l'oggetto, poi l'indirizzo intero, poi il dominio più lungo.
    var weight: Int {
        ((oggetto ?? "").isEmpty ? 0 : 10_000) + (mittente.hasPrefix("@") ? 0 : 1_000) + mittente.count
    }
}

/// Tutte le mail di una cartella in un'altra («PERSONALE/Banca X» → «FINANZA/Banca X»).
struct MailMerge: Codable, Equatable {
    var da: String
    var a: String
}

/// Le mail di un mittente che vanno nella stessa cartella.
struct MailGroup: Identifiable, Equatable {
    var id: String { address + "→" + folder + (sent ? "→inviate" : "") }
    let address: String
    let name: String
    let folder: String
    var messages: [MailMsg]
    /// Mail scritte da te a `address`.
    var sent = false
    var bytes: Int64 { messages.reduce(0) { $0 + $1.size } }
}

struct MailSender: Identifiable, Equatable {
    var id: String { address }
    let address: String
    let name: String
    let count: Int
    let bytes: Int64
    let unread: Int
    let bulk: Bool
    let last: Date
}

enum MailSorter {
    // MARK: Nomi delle cartelle

    /// Ripulisce un percorso proposto: al massimo tre livelli, niente caselle di servizio. nil = non accettabile.
    static func folder(_ raw: String) -> String? {
        let parts = raw.precomposedStringWithCanonicalMapping.split(separator: "/", omittingEmptySubsequences: true).map {
            $0.components(separatedBy: .controlCharacters).joined()
                .replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\\", with: "-")
                .trimmingCharacters(in: .whitespaces)
        }
        guard !parts.isEmpty, parts.count <= 3,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.count <= 60 }) else { return nil }
        let path = parts.joined(separator: "/")
        guard MailBoxKind.of(path: path) == .user, !["inbox", "[gmail]", "[google mail]"].contains(parts[0].lowercased()) else { return nil }
        return path
    }

    /// Se la cartella esiste già con maiuscole diverse, si usa quella: niente doppioni «Banche» e «banche».
    static func reuse(_ path: String, existing: [String]) -> String {
        func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if let e = existing.first(where: { same($0, path) }) { return e }
        // «0 INBOX» e «1. INBOX» sono la stessa cartella.
        if isTray(path), let e = existing.first(where: isTray) { return e }
        // Se no si riusa la parte che c'è già: «finanza/Tasse» → «FINANZA/Tasse».
        guard let cut = path.lastIndex(of: "/") else {
            return existing.lazy.compactMap { $0.split(separator: "/").first.map(String.init) }.first { same($0, path) } ?? path
        }
        return reuse(String(path[..<cut]), existing: existing) + path[cut...]
    }

    /// Le cartelle da creare, prima quelle che contengono le altre.
    static func toCreate(_ wanted: Set<String>, existing: Set<String>) -> [String] {
        var out = Set<String>()
        for w in wanted {
            let p = w.split(separator: "/").map(String.init)
            for n in 1...max(1, p.count) { out.insert(p.prefix(n).joined(separator: "/")) }
        }
        return out.subtracting(existing).sorted { ($0.split(separator: "/").count, $0) < ($1.split(separator: "/").count, $1) }
    }

    /// Fra le cartelle da creare, quelle che Mail non dovrebbe conoscere: se le conosce, il suo indice è rimasto indietro.
    /// Una cartella che ne contiene di già note può mancare dall'indice senza che sia un problema.
    static func unexpected(_ create: [String], existing: [String]) -> [String] {
        create.filter { c in !existing.contains { $0.hasPrefix(c + "/") } }
    }

    // MARK: Proposta senza Claude

    private enum Topic { case bank, tax, utility, shop, travel, health, social, tech, work, learn, family, news }

    private static let words: [(Topic, [String])] = [
        (.tax, ["agenziaentrate", "agenzia entrate", "inps", "inail", "f24", "commercialista", "dichiarazione dei redditi", "730", "fattura elettronica"]),
        (.bank, ["banca", "bank", "bapr", "unicredit", "intesa sanpaolo", "intesasanpaolo", "fineco", "paypal", "nexi", "postepay", "poste italiane", "findomestic", "santander",
                 "compass", "american express", "satispay", "revolut", "n26", "hype", "scalapay", "klarna", "estratto conto", "bonifico", "assicurazion", "unipol", "generali"]),
        (.utility, ["enel", "enegan", "eni plenite", "plenitude", "a2a", "lifegate", "acea", "bolletta", "telecom", "vodafone", "windtre", "fastweb", "iliad", "sky italia", "edison"]),
        (.shop, ["amazon", "ebay", "zalando", "ikea", "vinted", "subito", "mediaworld", "unieuro", "temu", "shein", "swappie", "refurbed", "glovo", "poste.it", "decathlon", "ordine", "spedizione", "consegna", "bartolini", "gls", "dhl", "corriere"]),
        (.travel, ["booking.com", "airbnb", "ryanair", "easyjet", "volotea", "trainline", "skyscanner", "expedia", "flixbus", "trenitalia", "italotreno", "ita airways", "check-in", "carta d'imbarco", "prenotazione"]),
        (.health, ["ospedale", "farmacia", "referto", "medico", "fascicolo sanitario", "ambulatorio", "clinica", "dentist"]),
        (.social, ["facebook", "facebookmail", "instagram", "linkedin", "twitter", "x.com", "tiktok", "pinterest", "youtube"]),
        (.tech, ["apple", "icloud", "google", "microsoft", "github", "dropbox", "adobe", "anthropic", "openai", "aruba", "password", "codice di verifica", "nuovo accesso",
                 "zoom", "canva", "evernote", "setapp", "spotify", "netflix", "mega.nz", "notion", "supabase"]),
        (.learn, ["udemy", "coursera", "duolingo", "babbel", "mindvalley", "academy", "accademia"]),
        (.work, ["amway", "sikla", "n21", "network 21", "espring", "coni", "cud", "busta paga"]),
    ]

    /// Parola intera: «coni» non deve riconoscersi in «iconico», né «enel» in «genelec».
    private static func has(_ text: String, _ word: String) -> Bool {
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? nil : text[r.upperBound]
            // «assicurazion» e «dentist» sono radici: dopo possono avere altre lettere.
            let stem = word == "assicurazion" || word == "dentist"
            if !(before?.isLetter ?? false), !(before?.isNumber ?? false), stem || !((after?.isLetter ?? false) || (after?.isNumber ?? false)) { return true }
            from = r.upperBound
        }
        return false
    }

    /// Una cartella per il mittente, guardando indirizzo, nome e oggetti. Vuota = non lo so: la mail resta dov'è.
    static func localFolder(address: String, name: String, subjects: [String], bulk: Bool, tree: MailTree, existing: [String] = []) -> String {
        // Prima una cartella che c'è già con lo stesso nome («Banche» anche se sta altrove), poi una nuova.
        func ideal(_ t: MailTree) -> String { topicFolder(address: address, name: name, subjects: subjects, bulk: bulk, tree: t) }
        for t in [MailTree.numbered, .simple] {
            if let e = sameName(ideal(t), in: existing) { return e }
        }
        return tree == .mine ? "" : ideal(tree)
    }

    /// L'unica cartella esistente con lo stesso ultimo nome. Se ce n'è più d'una non si indovina.
    private static func sameName(_ path: String, in existing: [String]) -> String? {
        guard let leaf = path.split(separator: "/").last else { return nil }
        let hits = existing.filter { e in
            guard let l = e.split(separator: "/").last else { return false }
            return String(l).compare(String(leaf), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Dove tieni già le mail di ogni mittente: se almeno due su tre stanno in una tua cartella, quella è la sua.
    /// Vuota = il mittente scrive per le «Rate in corso»: le sue mail nuove le sistemi tu.
    static func habits(_ messages: [MailMsg]) -> [String: String] {
        var out: [String: String] = [:]
        // Chi scrive per una pratica in corso può averne molte: la cartella non si indovina dal mittente.
        let cases = Set(messages.filter { $0.kind == .user && isLocked($0.box) }.map(\.address))
        // «1. INBOX» è la cartella delle cose da guardare: non è la casa di nessuno.
        for (address, list) in Dictionary(grouping: messages.filter { $0.kind == .user && !isTray($0.box) && !isBin($0.box) }, by: \.address) where !address.isEmpty {
            let folders = Dictionary(grouping: list, by: \.box).mapValues(\.count)
            if let top = folders.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 3 >= list.count * 2 { out[address] = top.key }
        }
        for address in cases where !address.isEmpty { out[address] = "" }
        return out
    }

    /// «Rate in corso»: dentro c'è una cartella per pratica, con nomi scelti a mano. Neatnik non ci mette e non ci toglie nulla.
    static func isLocked(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.range(of: #"^(\d+\. ?)?rate in corso$"#, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static let tray = "1. INBOX"
    static func isTray(_ path: String) -> Bool { path.range(of: #"^\d+\.? INBOX$"#, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Dove finiscono le copie doppie: le guardi e le elimini tu. Neatnik non le riprende e non la conta come casa di nessuno.
    static let bin = "Da eliminare"
    static func isBin(_ path: String) -> Bool { path.compare(bin, options: .caseInsensitive) == .orderedSame }

    /// Le copie in più della stessa mail nella stessa cartella. Una resta sempre al suo posto.
    /// Devono coincidere mittente, data, oggetto e codice della mail; senza codice, anche la dimensione. Nel dubbio non è una copia.
    static func copies(_ messages: [MailMsg], account: MailAccount) -> [MailMsg] {
        let mine = messages.filter { m in
            m.account == account.id && !m.kind.isSystem && !m.address.isEmpty && !isLocked(m.box) && !isBin(m.box)
                // Con Gmail la stessa mail può stare sotto più etichette: non è una copia.
                && m.places.count <= 1 && m.sent != nil
        }
        var out: [MailMsg] = []
        for list in Dictionary(grouping: mine, by: { "\($0.box)|\($0.code != 0 ? "c\($0.code)" : "d\($0.size)")|\($0.key)" }).values where list.count > 1 {
            // Resta quella con la bandierina, poi quella già letta, poi la più vecchia. Le altre con la bandierina non si toccano.
            func rank(_ m: MailMsg) -> (Int, Int, Int64) { (m.flagged ? 0 : 1, m.read ? 0 : 1, m.id) }
            out += list.sorted { rank($0) < rank($1) }.dropFirst().filter { !$0.flagged }
        }
        return out.sorted { ($0.box, $0.id) < ($1.box, $1.id) }
    }

    private static func topicFolder(address: String, name: String, subjects: [String], bulk: Bool, tree: MailTree) -> String {
        let who = (address + " " + name).lowercased()
        let what = subjects.prefix(8).joined(separator: " · ").lowercased()
        var topic = words.first { $0.1.contains { has(who, $0) } }?.0
        // Le parole dell'oggetto contano solo se non è una newsletter («paga con PayPal» nelle offerte).
        if topic == nil && !bulk { topic = words.first { $0.1.contains { has(what, $0) } }?.0 }
        if bulk && (topic == nil || topic == .shop || topic == .travel) { topic = .news }
        guard let topic, tree != .mine else { return "" }
        switch (topic, tree) {
        case (.bank, .numbered): return "4. FINANZA E FISCO/Banche"
        case (.tax, .numbered): return "4. FINANZA E FISCO/Tasse"
        case (.utility, .numbered): return "4. FINANZA E FISCO/Utenze"
        case (.shop, .numbered): return "7. PERSONALE/Acquisti"
        case (.travel, .numbered): return "7. PERSONALE/Viaggi"
        case (.health, .numbered): return "7. PERSONALE/Benessere"
        case (.family, .numbered): return "7. PERSONALE"
        case (.tech, .numbered): return "8. TECNOLOGIA"
        case (.work, .numbered): return "3. BUSINESS"
        case (.learn, .numbered): return "5. FORMAZIONE"
        case (.social, .numbered), (.news, .numbered): return "9. NEWSLETTER"
        case (.social, .simple), (.news, .simple): return "Newsletter"
        // Le mail di famiglia e gli avvisi di accesso si lasciano in vista.
        case (.family, .simple), (.tech, .simple): return ""
        case (_, .simple): return "Documenti"
        case (_, .mine): return ""
        }
    }

    // MARK: Analisi

    /// I tuoi indirizzi, letti dalla posta inviata: Mail non sempre li dice. Chi vi compare di rado non conta.
    static func writers(_ messages: [MailMsg]) -> Set<String> {
        let sent = messages.filter { $0.kind == .sent && !$0.address.isEmpty }
        return Set(Dictionary(grouping: sent, by: \.address).filter { $0.value.count * 10 >= sent.count }.keys)
    }

    static func senders(_ messages: [MailMsg]) -> [MailSender] {
        var out: [MailSender] = []
        for (address, list) in Dictionary(grouping: messages, by: \.address) where !address.isEmpty {
            var bytes: Int64 = 0, unread = 0, bulk = 0
            var latest = list[0]
            for m in list {
                bytes += m.size
                if !m.read { unread += 1 }
                if m.bulk { bulk += 1 }
                if m.date > latest.date { latest = m }
            }
            out.append(MailSender(address: address, name: latest.name, count: list.count, bytes: bytes,
                                  unread: unread, bulk: bulk * 2 > list.count, last: latest.date))
        }
        return out.sorted { $0.count != $1.count ? $0.count > $1.count : $0.address < $1.address }
    }

    // MARK: Piano

    /// Le mail che si possono riordinare: mai inviate, bozze, indesiderata e cestino; mai quelle contrassegnate o recenti.
    static func movable(_ messages: [MailMsg], account: MailAccount, scope: MailScope, keepDays: Int, merges: [MailMerge] = [], already: Set<String> = [], now: Date = Date()) -> [MailMsg] {
        let whole = Set(merges.map(\.da))
        let limit = now.addingTimeInterval(-Double(keepDays) * 86_400)
        return messages.filter { m in
            // Già arrivata nell'altra casella (Gmail può tenerne una copia): non si porta due volte.
            if !already.isEmpty && already.contains(m.key) { return false }
            if m.kind == .user && (isLocked(m.box) || isBin(m.box)) { return false }
            // Una cartella che si unisce a un'altra si sposta tutta, comprese le mail contrassegnate e le tue risposte.
            if m.account == account.id && m.kind == .user && whole.contains(m.box) { return !m.address.isEmpty }
            return m.account == account.id && scope.covers(m.kind) && !m.flagged && !m.address.isEmpty
                && !account.addresses.contains(m.address)
                && !m.places.contains { MailBoxKind.of(path: $0).isSystem }
                && (m.kind != .inbox || keepDays == 0 || m.date < limit)
        }
    }

    /// `own`: la cartella di ogni mittente; chi sta in una cartella generale passa nella sua, chi ne ha una scelta da te resta lì.
    /// `cross`: le cartelle sono in un'altra casella. `ideas` = false: si muove solo ciò che dice una regola. `rest`: dove va ciò che non si riconosce.
    /// Assegna ogni mail a una cartella: prima le regole (tue e di Claude), poi dove tieni già quel mittente, poi la proposta dell'app.
    static func plan(_ messages: [MailMsg], rules: [MailRule], tree: MailTree, existing: [String], habits: [String: String] = [:], merges: [MailMerge] = [],
                     own: [String: String] = [:], cross: Bool = false, ideas: Bool = true, rest: String = "") -> [MailGroup] {
        let joined = Dictionary(merges.filter { !isLocked($0.da) && !isLocked($0.a) }.map { ($0.da, $0.a) }, uniquingKeysWith: { _, b in b })
        // Le regole per mittente si cercano al volo: con migliaia di mail non si può scorrerle tutte ogni volta.
        let sorted = rules.sorted { $0.weight > $1.weight }
        let exact = Dictionary(grouping: sorted.filter { !$0.mittente.hasPrefix("@") }, by: { $0.mittente.lowercased() })
        let domains = sorted.filter { $0.mittente.hasPrefix("@") }
        var groups: [String: MailGroup] = [:]
        var reused: [String: String] = [:]
        for (address, list) in Dictionary(grouping: messages, by: \.address) {
            let candidates = ((exact[address] ?? []) + domains.filter { $0.matches(address: address, subject: $0.oggetto ?? "") })
                .sorted { $0.weight > $1.weight }
            let name = list.max { $0.date < $1.date }?.name ?? ""
            let recent = list.sorted { $0.date > $1.date }.map(\.subject)
            let bulk = list.filter(\.bulk).count * 2 > list.count
            var fallback = ""
            if ideas {
                fallback = own[address] ?? habits[address] ?? localFolder(address: address, name: name, subjects: recent, bulk: bulk, tree: tree, existing: existing)
                if fallback.isEmpty { fallback = rest }
            }
            for m in list {
                let raw = (m.kind == .user ? joined[m.box] : nil) ?? candidates.first { $0.matches(address: address, subject: m.subject) }?.cartella
                    // Quello che hai già archiviato tu si sposta solo con una regola tua o di Claude, mai per idea dell'app.
                    ?? (m.kind != .user ? fallback : ideas && own[address]?.hasPrefix(m.box + "/") == true ? own[address]! : "")
                var target = ""
                if let clean = folder(raw) {
                    target = reused[clean] ?? reuse(clean, existing: existing)
                    reused[clean] = target
                    // La posta nuova segue la cartella dove si è trasferita.
                    target = joined[target] ?? target
                }
                if isLocked(target) { target = "" }
                // Una mail già in una tua cartella si muove solo se c'è una destinazione, e mai verso dove sta già.
                if !cross && !target.isEmpty && m.places.union([m.box]).contains(target) { continue }
                let key = address + "→" + target
                groups[key, default: MailGroup(address: address, name: name, folder: target, messages: [])].messages.append(m)
            }
        }
        return groups.values.sorted { $0.messages.count != $1.messages.count ? $0.messages.count > $1.messages.count : $0.id < $1.id }
    }
}

extension MailSorter {
    /// Le mail che hai scritto tu, nella cartella della persona o dell'ente a cui scrivi.
    /// Solo se la cartella è una sola: se i destinatari stanno in cartelle diverse, o una mail riguarda le «Rate in corso», resta in «Inviati».
    static func sentPlan(_ messages: [MailMsg], account: MailAccount, rules: [MailRule], habits: [String: String], existing: [String],
                         keepDays: Int, already: Set<String> = [], now: Date = Date()) -> [MailGroup] {
        let limit = now.addingTimeInterval(-Double(keepDays) * 86_400)
        let sorted = rules.sorted { $0.weight > $1.weight }
        var groups: [String: MailGroup] = [:]
        for m in messages where m.account == account.id && m.kind == .sent && !m.flagged && !m.address.isEmpty
            && (keepDays == 0 || m.date < limit) && !already.contains(m.key) {
            var folders = Set<String>(), who = ""
            for r in m.to where !account.addresses.contains(r) && r != m.address {
                guard let raw = sorted.first(where: { $0.matches(address: r, subject: m.subject) })?.cartella ?? habits[r] else { continue }
                // Regola vuota o cartella protetta: la mail non si tocca.
                let f = folder(raw).map { reuse($0, existing: existing) } ?? ""
                folders.insert(f.isEmpty || isLocked(f) || isTray(f) ? "" : f)
                if who.isEmpty { who = r }
            }
            guard folders.count == 1, let f = folders.first, !f.isEmpty else { continue }
            groups[who + "→" + f, default: MailGroup(address: who, name: "", folder: f, messages: [], sent: true)].messages.append(m)
        }
        return groups.values.sorted { $0.messages.count != $1.messages.count ? $0.messages.count > $1.messages.count : $0.id < $1.id }
    }
}

// MARK: Registro (per annullare)

struct MailMove: Codable, Identifiable, Equatable {
    enum State: String, Codable {
        /// Chiesto a Mail, senza risposta certa.
        case asked = "chiesto"
        case moved = "spostata"
        case failed = "non spostata"
        case restored = "riportata"
    }
    let id: UUID
    let row: Int64
    let from: String
    let to: String
    let address: String
    let subject: String
    let key: String
    var state: State
    var note: String? = nil
    /// Data di arrivo prima dello spostamento, per accorgersi se cambia.
    var arrived: Date? = nil
    /// Nome del mittente (dalla 2.2.1: nei registri più vecchi c'è solo l'indirizzo).
    var name: String? = nil

    var outcome: String {
        switch state {
        case .asked: return "Non la ritrovo ancora: cercala in «\(to)» o in «\(from)»"
        case .moved: return "Ora è in «\(to)»"
        case .failed: return "È rimasta in «\(from)»" + (note.map { ". \($0)" } ?? "")
        case .restored: return "Riportata in «\(from)»"
        }
    }
}

struct MailRun: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let account: String
    let accountName: String
    /// La casella di destinazione; nil = la stessa.
    var into: String? = nil
    var auto: Bool? = nil
    /// Copie doppie messe da parte: hanno tutte gli stessi dati, quindi una vale l'altra.
    var copies: Bool? = nil
    var moves: [MailMove]
    var target: String { into ?? account }
    var movedCount: Int { moves.filter { $0.state == .moved }.count }
    /// Quelle da cercare quando si annulla: anche le richieste rimaste senza risposta.
    var undoable: [MailMove] { moves.filter { $0.state == .moved || $0.state == .asked } }
}

enum MailUndo {
    /// Le mail che non si vedono ancora nella cartella nuova.
    static func waiting(_ moves: [MailMove], in messages: [MailMsg], account: String) -> [MailMove] {
        var there = Set<String>()
        for m in messages where m.account == account { for p in m.places.union([m.box]) { there.insert(p + "\n" + m.key) } }
        return moves.filter { !there.contains($0.to + "\n" + $0.key) }
    }

    /// Cerca dove si trovano ora le mail spostate. Se due mail sono indistinguibili non si indovina: restano dove sono.
    static func find(_ moves: [MailMove], in messages: [MailMsg], account: String, copies: Bool = false) -> (found: [(move: MailMove, msg: MailMsg)], missing: [MailMove]) {
        let byKey = Dictionary(grouping: messages.filter { $0.account == account }, by: \.key)
        var found: [(move: MailMove, msg: MailMsg)] = [], missing: [MailMove] = []
        var used = Set<Int64>()
        for v in moves {
            let here = (byKey[v.key] ?? []).filter { $0.box == v.to || $0.places.contains(v.to) }
            if copies {
                // Copie della stessa mail: a ogni spostamento ne corrisponde una, mai due volte la stessa.
                if let m = here.first(where: { !used.contains($0.id) }) { used.insert(m.id); found.append((v, m)) } else { missing.append(v) }
            } else if here.count == 1 { found.append((v, here[0])) } else { missing.append(v) }
        }
        return (found, missing)
    }
}
