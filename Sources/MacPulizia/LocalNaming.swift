import Foundation

/// Nomi e cartelle senza Claude: si riconosce il documento dal testo (anche delle scansioni) con regole fisse
/// e si riusano le correzioni già fatte. Tutto resta sul Mac. Per chi usa Claude questa parte è spenta.
enum LocalNaming {
    static var active: Bool { !NamingPrefs.shared.usesClaude }

    // MARK: Che documento è

    struct Guess: Equatable { let desc: String; let topic: FolderPlan.Topic; let mini: String }

    /// Dal più specifico al più generico: una bolletta contiene anche la parola «fattura».
    static func guess(_ text: String) -> Guess? {
        let t = " " + OrgRules.fold(text.replacingOccurrences(of: "’", with: "'"))
            .split { $0.isWhitespace }.joined(separator: " ") + " "
        guard t.count > 12 else { return nil }
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
        if has("busta paga", "cedolino paga", "prospetto paga", "libro unico del lavoro") { return Guess(desc: "Busta paga", topic: .lavoro, mini: "Buste paga") }
        if has("certificazione unica") { return Guess(desc: "Certificazione unica", topic: .soldi, mini: "Tasse") }
        if has("modello 730", "mod. 730") { return Guess(desc: "Modello 730", topic: .soldi, mini: "Tasse") }
        if has("modello f24", "mod. f24", "delega irrevocabile") { return Guess(desc: "Modello F24", topic: .soldi, mini: "Tasse") }
        if has("bolletta") || (has("fornitura", "consumi", "consumo") && has(" kwh", " smc", "acqua potabile")) {
            let what = has(" kwh", "energia elettrica") ? " luce" : has(" smc", "gas naturale") ? " gas"
                : has("servizio idrico", "acqua") ? " acqua" : has("telefon", "fibra", "internet") ? " telefono" : ""
            return Guess(desc: "Bolletta" + what, topic: .casa, mini: "Bollette")
        }
        if has("estratto conto") { return Guess(desc: "Estratto conto", topic: .soldi, mini: "Banca") }
        if has("carta d'imbarco", "boarding pass") { return Guess(desc: "Carta d'imbarco", topic: .viaggi, mini: "Biglietti e prenotazioni") }
        if has("ricetta elettronica", "ricetta medica", "promemoria dematerializzata") { return Guess(desc: "Ricetta medica", topic: .salute, mini: "Documenti medici") }
        if has("referto", "esami di laboratorio", "valori di riferimento") { return Guess(desc: "Referto", topic: .salute, mini: "Documenti medici") }
        if has("curriculum vitae") { return Guess(desc: "Curriculum", topic: .lavoro, mini: "Curriculum") }
        if has("contratto di locazione") { return Guess(desc: "Contratto affitto", topic: .casa, mini: "Casa e affitto") }
        if has("contratto di lavoro", "lettera di assunzione") { return Guess(desc: "Contratto di lavoro", topic: .lavoro, mini: "Contratti") }
        if has("polizza") { return Guess(desc: "Polizza", topic: .casa, mini: "Contratti e assicurazioni") }
        if has("nota di credito") { return Guess(desc: "Nota di credito", topic: .soldi, mini: "Fatture") }
        if has("preventivo") { return Guess(desc: "Preventivo", topic: .soldi, mini: "Ricevute e preventivi") }
        if has(" fattura ") { return Guess(desc: "Fattura", topic: .soldi, mini: "Fatture") }
        if has("ordine di bonifico", "bonifico eseguito", "ricevuta bonifico", "bonifico sepa") { return Guess(desc: "Bonifico", topic: .soldi, mini: "Banca") }
        if has("ricevuta", "scontrino", "documento commerciale") { return Guess(desc: "Ricevuta", topic: .soldi, mini: "Ricevute e preventivi") }
        if has("conferma di prenotazione", "conferma prenotazione", "codice prenotazione") { return Guess(desc: "Prenotazione", topic: .viaggi, mini: "Biglietti e prenotazioni") }
        if has("pagella", "scheda di valutazione") { return Guess(desc: "Pagella", topic: .lavoro, mini: "Studio") }
        if has("attestato di") { return Guess(desc: "Attestato", topic: .lavoro, mini: "Studio") }
        return nil
    }

    private static let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto",
                                 "settembre", "ottobre", "novembre", "dicembre"]
    private static let labelledDate = try! NSRegularExpression(
        pattern: #"(?:data (?:di )?(?:emissione|fattura|documento|referto|ordine)|emess[ao] il|fattura (?:n\S*\s+)?\S{1,20} del|data)\s*:?\s*(?:il )?(\d{1,2})(?:[/.\-](\d{1,2})[/.\-]|\s+("#
            + months.joined(separator: "|") + #")\s+)((?:19|20)\d{2})(?!\d)"#, options: [.caseInsensitive])

    /// La data scritta accanto a «data emissione», «emessa il»… Una data qualsiasi non basta: potrebbe essere quella di nascita.
    static func date(in text: String) -> Date? {
        let ns = text as NSString
        for m in labelledDate.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            guard let d = Int(g(1)), let y = Int(g(4)),
                  let mo = Int(g(2)) ?? months.firstIndex(of: g(3).lowercased()).map({ $0 + 1 }), (1...12).contains(mo), y >= 1990,
                  let date = Calendar.current.date(from: DateComponents(year: y, month: mo, day: d)),
                  Calendar.current.component(.day, from: date) == d, date < Date().addingTimeInterval(86_400) else { continue }
            return date
        }
        return nil
    }

    // MARK: Nomi che non dicono niente

    private static let genericWords: Set<String> = ["documento", "documenti", "foto", "video", "schermata", "registrazione", "archivio",
                                                   "presentazione", "foglio di calcolo", "scan", "scansione", "scanner", "allegato", "file",
                                                   "pdf", "download", "immagine", "senza titolo", "untitled", "stampa", "print"]

    /// «Documento 12», «Scan», «a8f3kd92x»: il nome non aiuta, meglio leggere dentro.
    static func isGeneric(_ desc: String) -> Bool {
        let words = OrgRules.fold(desc).split { !$0.isLetter }.joined(separator: " ")
        if words.isEmpty || genericWords.contains(words) { return true }
        let t = desc.trimmingCharacters(in: .whitespaces)
        return !t.contains(" ") && t.count >= 8 && t.filter { $0.isNumber }.count >= 3
    }

    // MARK: Lettura del testo

    static let maxChars = 1500
    static let maxFiles = 3000

    static func readable(_ ext: String) -> Bool { ["pdf", "doc", "docx", "rtf", "odt", "txt"].contains(ext) }

    /// Le scansioni si leggono col riconoscimento del testo (1-2 secondi l'una) solo se il nome non dice niente.
    private static func wantsOCR(_ url: URL, ext: String, style: NameStyle) -> Bool {
        let stem = Renamer.stem(url)
        let rest = style.split(stem: stem, ext: ext)?.rest ?? Renamer.parse(stem: stem).rest
        return isGeneric(Renamer.describe(rest, ext: ext))
    }

    private static func cacheKey(_ url: URL, ext: String, ocr: Bool) -> String? {
        ExcerptCache.key(url, ext: ext, ocr: ocr).map { $0 + "|\(maxChars)" }
    }

    /// L'inizio di un documento; "" se non è un documento leggibile.
    static func text(_ url: URL, ext: String, style: NameStyle) -> String {
        guard readable(ext) else { return "" }
        let ocr = wantsOCR(url, ext: ext, style: style)
        if let c = ExcerptCache.shared.get([cacheKey(url, ext: ext, ocr: ocr)])[0] { return c }
        return Organizer.excerpt(for: url, maxChars: maxChars, ext: ext, ocr: ocr)
    }

    /// Legge i documenti in parallelo e mette da parte i testi: poi `text` risponde subito.
    static func warm(_ files: [(url: URL, ext: String)], style: NameStyle, progress: @escaping (Int, Int) -> Void) {
        guard active else { return }
        let docs = files.filter { readable($0.ext) }.prefix(maxFiles)
            .map { (url: $0.url, ext: $0.ext, key: cacheKey($0.url, ext: $0.ext, ocr: wantsOCR($0.url, ext: $0.ext, style: style))) }
        let known = ExcerptCache.shared.get(docs.map(\.key))
        let todo = docs.indices.filter { known[$0] == nil && docs[$0].key != nil }.map { docs[$0] }
        guard !todo.isEmpty else { return }
        final class Box: @unchecked Sendable { let lock = NSLock(); var pairs: [(String, String)] = [] }
        let box = Box()
        progress(0, todo.count)
        DispatchQueue.concurrentPerform(iterations: todo.count) { i in
            let t = autoreleasepool { text(todo[i].url, ext: todo[i].ext, style: style) }
            box.lock.lock()
            box.pairs.append((todo[i].key!, t))
            let n = box.pairs.count
            box.lock.unlock()
            if n % 5 == 0 || n == todo.count { progress(n, todo.count) }
        }
        ExcerptCache.shared.put(box.pairs)
    }

    // MARK: Migliorare la proposta

    /// Da dove viene la data della proposta.
    enum DateOrigin { case name, inside, file }
    struct Result {
        var parts: RenParts
        /// La proposta prima delle correzioni ricordate: è quella a cui si lega una correzione nuova.
        var base: RenParts
        var remembered = false; var dateFromText = false; var dateDropped = false
    }

    /// Completa la proposta ricavata dal nome: prima le correzioni ricordate, poi il testo del documento.
    static func improve(_ p: RenParts, date origin: DateOrigin, text: @autoclosure () -> String,
                        style: NameStyle = .current) -> Result {
        var r = Result(parts: p, base: p)
        let t = text()
        if r.parts.ente.isEmpty, let e = Renamer.findEnte(in: t) {
            r.parts.ente = e
            r.parts.desc = Renamer.removeEnte(e, from: r.parts.desc, ext: p.ext)
        }
        if isGeneric(r.parts.desc), let g = guess(t) { r.parts.desc = g.desc }
        if NamingPrefs.fixKey(desc: p.desc, ente: p.ente) == nil { r.base = r.parts }
        if let f = NamingPrefs.shared.fix(desc: p.desc, ente: p.ente) ?? NamingPrefs.shared.fix(desc: r.parts.desc, ente: r.parts.ente) {
            r.parts.desc = f.descrizione
            r.parts.ente = f.ente
            r.remembered = true
        }
        if origin != .name {
            if let d = date(in: t) {
                r.parts.date = d
                r.parts.precisione = .giorno
                r.dateFromText = true
            } else if origin == .file && style.quandoData == .documenti {
                // «Solo quando serve»: il giorno in cui il file è stato scaricato non è la data del documento.
                r.parts.date = nil
                r.dateDropped = true
            }
        }
        return r
    }

    /// Rinomina: completa le proposte dell'elenco.
    static func improve(_ files: inout [RenFile], style: NameStyle, progress: @escaping (Int, Int) -> Void) {
        guard active else { return }
        warm(files.map { ($0.url, $0.ext) }, style: style, progress: progress)
        for i in files.indices {
            let f = files[i]
            let origin: DateOrigin = f.dateSource == "dal nome" ? .name : (f.dateSource == "dalla creazione del file" ? .file : .inside)
            let r = improve(f.parts, date: origin, text: text(f.url, ext: f.ext, style: style), style: style)
            files[i].desc = r.parts.desc
            files[i].ente = r.parts.ente
            files[i].date = r.parts.date
            files[i].precisione = r.parts.precisione
            files[i].remembered = r.remembered
            files[i].localDesc = r.base.desc
            files[i].localEnte = r.base.ente
            if r.dateFromText { files[i].dateSource = "dal testo" }
            if r.dateDropped { files[i].dateSource = "non trovata" }
        }
    }

    /// Organizza: i documenti finiti in «Altro» perché il nome non dice niente si mettono al posto giusto guardando il testo.
    static func place(_ files: inout [OrgFile], topics: [String: [String]]) {
        guard active, let plan = NamingPrefs.shared.plan else { return }
        let other = OrgRules.fold(plan.name(.altro))
        for i in files.indices where files[i].dirID == nil && OrgRules.fold(files[i].macro) == other && files[i].mini == files[i].kind {
            guard let g = guess(text(files[i].url, ext: fileExt(files[i].url), style: .of(.organize))) else { continue }
            let p = plan.place(g.topic, g.mini)
            (files[i].macro, files[i].mini) = Archive.matchExisting(p.macro, p.mini, topics)
        }
    }

    static func fileExt(_ url: URL) -> String {
        let e = Renamer.realExt(url)
        return e.isEmpty ? (Renamer.sniffExtension(url) ?? "") : e
    }
}
