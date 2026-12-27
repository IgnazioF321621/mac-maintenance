import Foundation

// Una cartella per ogni mittente senza chiedere niente a nessuno: l'app ricava da sola il nome dell'azienda o della persona.

extension MailSorter {
    /// Da quante mail in su un mittente ha la sua cartella; sotto, resta in quella generale.
    static let ownFolderFrom = 2
    static let people = "7. PERSONALE/Persone"

    /// Le cartelle generali: chi ci sta dentro si può spostare in una sottocartella sua.
    static let general: Set<String> = [
        "2. ARCHIVIO", "3. BUSINESS", "4. FINANZA E FISCO", "4. FINANZA E FISCO/Banche", "4. FINANZA E FISCO/Tasse", "4. FINANZA E FISCO/Utenze",
        "4. FINANZA E FISCO/Assicurazioni", "5. FORMAZIONE", "7. PERSONALE", "7. PERSONALE/Acquisti", "7. PERSONALE/Viaggi", "7. PERSONALE/Benessere",
        people, "8. TECNOLOGIA", "9. NEWSLETTER",
    ]

    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func squeeze(_ s: String) -> String { String(fold(s).unicodeScalars.filter(CharacterSet.alphanumerics.contains)) }

    /// Indirizzi che chiunque può avere: il mittente è la persona, non il dominio.
    private static let mailboxes: Set<String> = [
        "gmail", "googlemail", "icloud", "me", "mac", "hotmail", "outlook", "live", "msn", "yahoo", "ymail", "libero", "virgilio", "alice", "tin", "tim", "tiscali", "inwind", "iol",
        "email", "fastwebnet", "aol", "proton", "protonmail", "gmx", "pec", "legalmail", "aruba",
    ]
    /// Servizi che spediscono per conto di altri: vale il nome scritto nella mail.
    private static let carriers: Set<String> = [
        "substack", "shopify", "shopifyemail", "stripe", "kajabimail", "mailchimp", "sendgrid", "zendesk", "docusign", "privaterelay", "appleid", "marketplace", "trustpilotmail", "sendcloud", "gumroad",
    ]
    private static let endings: Set<String> = ["com", "it", "net", "org", "io", "co", "eu", "ai", "app", "de", "fr", "uk", "me", "tv", "info", "health", "gov", "edu"]

    /// «no-reply@mail.negozio.co.uk» → «negozio». Riconosce anche gli indirizzi nascosti di Apple («info_at_negozio_com_…@icloud.com»).
    static func brand(_ address: String) -> String {
        let parts = address.lowercased().split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return "" }
        if let at = parts[0].range(of: "_at_") {
            let words = parts[0][at.upperBound...].split(separator: "_").map(String.init)
            if let end = words.firstIndex(where: endings.contains), end > 0 { return words[end - 1] }
        }
        let host = parts[1].split(separator: ".").map(String.init)
        guard host.count >= 2 else { return "" }
        // «.co.uk», «.gov.it»: il nome sta un posto prima.
        let i = host.count >= 3 && ["co", "com", "gov", "org", "edu", "ac"].contains(host[host.count - 2]) ? host.count - 3 : host.count - 2
        return host[i]
    }

    /// Il nome della cartella: «Quad Lock», «Enel», «Giulia Rossi». Vuoto = non si capisce chi è.
    static func senderName(address: String, name: String) -> String {
        let label = brand(address)
        guard !label.isEmpty else { return "" }
        // Il nome si ripulisce: è scritto da estranei e non deve creare sottocartelle o andare a capo.
        let clean = name.components(separatedBy: .controlCharacters).joined(separator: " ")
            .replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ":", with: " ").replacingOccurrences(of: "\"", with: "")
        let words = clean.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }.filter { !$0.isEmpty }
        if mailboxes.contains(label) { return person(words) }
        if carriers.contains(label) {
            // «Bottega X tramite Y»: conta chi scrive. Un nome lungo è una frase, non un mittente.
            let who = words.prefix { !["tramite", "via", "da", "from"].contains($0.lowercased()) }
            return (1...4).contains(who.count) ? String(who.joined(separator: " ").prefix(40)) : ""
        }
        // Le parole del nome che formano il dominio danno la scrittura giusta: «Quad Lock» per «quadlockcase».
        let target = squeeze(label)
        for start in words.indices {
            for end in stride(from: words.count, to: start, by: -1) {
                let joined = squeeze(words[start..<end].joined())
                if joined == target || (joined.count >= 4 && target.hasPrefix(joined)) { return words[start..<end].joined(separator: " ") }
            }
        }
        return label.prefix(1).uppercased() + label.dropFirst()
    }

    private static func person(_ words: [String]) -> String {
        guard (2...3).contains(words.count), words.contains(where: { Organizer.firstNames.contains(fold($0)) }),
              words.allSatisfy({ $0.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" } }) else { return "" }
        return words.map { $0.prefix(1).uppercased() + ($0.dropFirst().contains(where: \.isLowercase) ? String($0.dropFirst()) : $0.dropFirst().lowercased()) }.joined(separator: " ")
    }

    /// `refile` = false: chi ha già un posto, anche in una cartella generale, resta lì.
    /// La cartella di ogni mittente. Chi ne ha già una sua ci resta; chi non si riconosce non compare e la sua posta rimane dov'è.
    static func ownFolders(_ messages: [MailMsg], habits: [String: String], existing: [String], mine: Set<String> = [], refile: Bool = true) -> [String: String] {
        var base: [String: (category: String, name: String, count: Int)] = [:], out: [String: String] = [:]
        for (address, list) in Dictionary(grouping: messages, by: \.address) where !address.isEmpty && !mine.contains(address) {
            let habit = habits[address]
            if let habit, !refile || !general.contains(habit) { out[address] = habit; continue }
            let latest = list.max { $0.date < $1.date }?.name ?? ""
            let who = senderName(address: address, name: latest)
            let bulk = list.filter(\.bulk).count * 2 > list.count
            var category = habit ?? ""
            if category.isEmpty { category = localFolder(address: address, name: latest, subjects: [], bulk: false, tree: .numbered) }
            if category.isEmpty && !bulk && mailboxes.contains(brand(address)) { category = who.isEmpty ? "" : people }
            if category.isEmpty {
                category = localFolder(address: address, name: latest, subjects: list.sorted { $0.date > $1.date }.prefix(8).map(\.subject), bulk: bulk, tree: .numbered)
            }
            guard !category.isEmpty else { continue }
            base[address] = (category, who, list.count)
        }
        // Gli indirizzi della stessa azienda vanno insieme, nella categoria in cui scrive di più.
        for (_, group) in Dictionary(grouping: base, by: { squeeze($0.value.name) }) {
            let total = group.reduce(0) { $0 + $1.value.count }
            let first = group.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.value
            for (address, v) in group {
                if v.name.isEmpty || total < ownFolderFrom { out[address] = v.category; continue }
                out[address] = reuse(first.category + "/" + first.name, existing: existing)
            }
        }
        return out
    }
}
