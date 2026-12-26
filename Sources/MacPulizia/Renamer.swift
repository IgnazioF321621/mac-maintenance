import Foundation
import PDFKit
import ImageIO

/// Un file da rinominare.
struct RenFile: Identifiable {
    let id: Int
    let url: URL
    /// Percorso relativo alla cartella scelta (es. "Fatture/scan 001.pdf").
    let rel: String
    let size: Int64
    let kind: String
    /// Data del documento: dal nome, dai dati della foto o del PDF, altrimenti dalla creazione.
    var date: Date?
    var dateSource: String
    var desc: String
    /// Azienda, ente o persona (es. Enel, Agenzia delle Entrate, Mamma): va tra parentesi quadre.
    var ente: String = ""
    /// Parola dopo la data (es. «saldo»): tiene il pagamento subito dopo la sua bolletta.
    var dopo: String = ""
    var byClaude = false
    var include = true
    var newName = ""
    var excerpt = ""
    /// Estensione da aggiungere ai file che non ce l'hanno (riconosciuta dal contenuto, es. «jpg»).
    var addedExt = ""
    /// Quanto si sa della data (nil = giorno intero).
    var precisione: NameStyle.DateFormat?
    /// La proposta ricavata dal nome, prima delle correzioni.
    var localDesc = "", localEnte = ""
    /// Corretto con la matita: si ricorda per la volta dopo.
    var edited = false
    /// Nome preso da una correzione fatta in passato.
    var remembered = false

    var parts: RenParts { RenParts(desc: desc, ente: ente, date: date, dopo: dopo, ext: ext, precisione: precisione) }
    var name: String { url.lastPathComponent }
    /// Estensione finale: quella attuale, oppure quella riconosciuta dal contenuto.
    var ext: String { Renamer.realExt(url).isEmpty ? addedExt : Renamer.realExt(url) }
    var unchanged: Bool { newName.isEmpty || newName == name }
}

enum Renamer {
    static let maxFiles = 3000

    // MARK: Estensione vera (1.8.1)

    /// L'estensione vera del file, oppure "" se non ne ha una: «Noleggio_21.02» finisce con una data
    /// (giorno.mese), non con un'estensione. Contano come estensione solo lettere e cifre con almeno una lettera.
    static func realExt(_ url: URL) -> String {
        let e = url.pathExtension
        guard !e.isEmpty, !e.contains(" "), e.count <= 10,
              e.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
              e.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return "" }
        return e.lowercased()
    }

    /// Il nome senza l'estensione vera («Noleggio_21.02» resta intero).
    static func stem(_ url: URL) -> String {
        realExt(url).isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    // MARK: Raccolta (sola lettura)

    struct Collected { var files: [RenFile] = []; var skipped = 0; var cloudOnly: [URL] = []; var tooMany = false
        /// File modificati nell'ultimo minuto (forse ancora in download o aperti): lasciati fuori, salvo «Includi comunque».
        var recent: [URL] = []
        var skippedCloud: Int { cloudOnly.count } }

    /// Un file modificato da meno di così si considera ancora in lavorazione (1.10.3: era 10 minuti).
    static let busySeconds: TimeInterval = 60

    /// Le cartelle che non si possono scegliere: troppo ampie o gestite da macOS e dalle app.
    static func refusal(forRoot root: URL) -> String? {
        let p = root.standardizedFileURL.path
        let home = Safety.home.path
        if p == "/" || p == home { return "Scegli una cartella più precisa (per esempio Download o una sua sottocartella)." }
        if let why = ExternalDisk.refusal(root) { return why }
        if Safety.isProtected(root) { return "Questa cartella è di sistema o di un'app (Foto, Musica…): non si tocca." }
        // iCloud Drive vive dentro la Libreria, ma sono file tuoi (per esempio trascinati dal Finder).
        let cloud = Safety.iCloudDrive.path
        if p.hasPrefix(cloud + "/") { return nil }
        for bad in ["/Applications", home + "/Applications", home + "/Library", home + "/.Trash"] where p == bad || p.hasPrefix(bad + "/") {
            return "Questa cartella contiene app o dati di macOS: non si tocca."
        }
        return nil
    }

    /// Segni che una cartella è un progetto (programmi, siti…): rinominare i file lo romperebbe.
    static let projectMarkers = [".git", "package.json", "Package.swift", ".xcodeproj", "node_modules", "venv", ".venv", "Makefile", "pom.xml"]

    static func isProject(_ dir: URL) -> Bool {
        let fm = FileManager.default
        if projectMarkers.contains(where: { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }) { return true }
        let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
    }

    static func collect(root: URL, recursive: Bool, only: [URL]? = nil, includeRecent: Bool = false,
                        style: NameStyle = .current) -> Collected {
        var out = Collected()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
                                      .fileSizeKey, .contentModificationDateKey, .creationDateKey,
                                      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isHiddenKey]
        let recent = Date().addingTimeInterval(-busySeconds)
        var urls: [URL] = []
        if let only {
            urls = only
        } else {
            var queue = [root]
            while let dir = queue.first {
                queue.removeFirst()
                if dir != root && isProject(dir) { out.skipped += 1; continue }
                let items = FolderReader.list(dir, keys: keys)
                for u in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                    let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                    if v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true {
                        if recursive && !Safety.isProtected(u) { queue.append(u) }
                    } else {
                        urls.append(u)
                    }
                }
                if urls.count > maxFiles { out.tooMany = true; break }
            }
        }
        var nextID = 0
        for url in urls {
            if out.files.count >= maxFiles { out.tooMany = true; break }
            let v = try? url.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true, v?.isPackage != true, v?.isSymbolicLink != true, v?.isAliasFile != true,
                  v?.isHidden != true else { out.skipped += 1; continue }
            let name = url.lastPathComponent
            // File di servizio dello scanner: non si rinominano (Organizza li mette in «Da eliminare»).
            if name.hasPrefix(".") || Organizer.skipNames.contains(name) || Organizer.skipExtensions.contains(url.pathExtension.lowercased())
                || Organizer.isScannerJunk(url) {
                out.skipped += 1; continue
            }
            if Safety.isProtected(url) || refusal(forRoot: url.deletingLastPathComponent()) != nil { out.skipped += 1; continue }
            if Safety.isCloudOnly(url, values: v) { out.cloudOnly.append(url); continue }
            if !includeRecent, let m = v?.contentModificationDate, m > recent { out.recent.append(url); continue }
            // File senza estensione (es. «Ginevra - CI Fronte»): il tipo si riconosce dal contenuto
            // e l'estensione giusta si aggiunge rinominando. Se non si riconosce, il file resta com'è.
            var addedExt = ""
            if realExt(url).isEmpty {
                guard let sniffed = sniffExtension(url) else { out.skipped += 1; continue }
                addedExt = sniffed
            }
            // Codice, font e installer: rinominarli può rompere qualcosa.
            let ext = addedExt.isEmpty ? realExt(url) : addedExt
            if ["Codice", "Font", "Installer"].contains(Organizer.kindName(ext)) { out.skipped += 1; continue }
            var stem = addedExt.isEmpty ? url.deletingPathExtension().lastPathComponent : name
            // Nome già sistemato: «[Ente] …» → l'ente si conserva.
            var bracketEnte: String?
            if let r = stem.range(of: #"^\s*\[[^\]]+\]\s*"#, options: .regularExpression) {
                bracketEnte = clean(String(stem[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[] ")))
                stem = String(stem[r.upperBound...])
            }
            // Stile diverso da quello originale: chi, data e descrizione possono essere in un altro ordine.
            let split = style.split(stem: stem, ext: ext)
            if bracketEnte == nil { bracketEnte = split?.ente }
            let parsed = split.map { (date: $0.date, rest: $0.rest, after: $0.after) } ?? parse(stem: stem)
            var date = parsed.date
            var source = "dal nome"
            if date == nil, let d = embeddedDate(url, ext: ext) { date = d; source = ext == "pdf" ? "dal PDF" : "dalla foto" }
            if date == nil {
                date = [v?.creationDate, v?.contentModificationDate].compactMap { $0 }.min()
                source = "dalla creazione del file"
            }
            let kind = Organizer.kindName(ext)
            let rel = url.path.hasPrefix(root.path + "/") ? String(url.path.dropFirst(root.path.count + 1)) : name
            var desc = describe(parsed.rest, ext: ext)
            var ente = bracketEnte ?? NamingPrefs.shared.learnedEnte(in: stem) ?? findEnte(in: stem)
            if ente == nil && ext == "pdf" { ente = findEnte(in: Organizer.excerpt(for: url, maxChars: 1200, ext: ext)) }
            if let e = ente { desc = removeEnte(e, from: desc, ext: ext) }
            var file = RenFile(id: nextID, url: url, rel: rel, size: Int64(v?.fileSize ?? 0), kind: kind,
                                     date: date, dateSource: source, desc: desc, ente: ente ?? "", dopo: clean(parsed.after), addedExt: addedExt)
            file.precisione = split?.precisione
            file.localDesc = desc
            file.localEnte = ente ?? ""
            out.files.append(file)
            nextID += 1
        }
        return out
    }

    // MARK: Data

    private static let datePatterns: [(String, [Int])] = [
        // 2024-03-15, 20240315, IMG_20240315_103215, 2024.03.15 → anno, mese, giorno
        (#"(?<!\d)((?:19|20)\d{2})[-_. ]?(0[1-9]|1[0-2])[-_. ]?(0[1-9]|[12]\d|3[01])(?!\d)"#, [1, 2, 3]),
        // 15-03-2024, 15.03.2024, 15_3_2024 → giorno, mese, anno
        (#"(?<!\d)(0?[1-9]|[12]\d|3[01])[-_. ](0?[1-9]|1[0-2])[-_. ]((?:19|20)\d{2})(?!\d)"#, [3, 2, 1]),
        // 15.03.24, 15-03-24 → giorno, mese, anno a due cifre
        (#"(?<!\d)(0?[1-9]|[12]\d|3[01])[-_.](0?[1-9]|1[0-2])[-_.](\d{2})(?!\d)"#, [3, 2, 1]),
        // 2026-03 (solo anno e mese, come nei nomi già sistemati) → giorno 1
        (#"(?<!\d)((?:19|20)\d{2})[-_.](0[1-9]|1[0-2])()(?![\d-])"#, [1, 2, 3]),
    ]

    /// «2026-03 …» all'inizio del nome (non «2026-03-15», che è una data intera).
    private static let leadingMonth = try! NSRegularExpression(pattern: #"^\s*((?:19|20)\d{2})-(0[1-9]|1[0-2])(?![\d-])(?:\s+|$)"#)

    private static let dateRegexes: [(NSRegularExpression, [Int])] = datePatterns.compactMap { p, o in
        (try? NSRegularExpression(pattern: p)).map { ($0, o) }
    }

    /// Trova una data nel nome e la toglie. Toglie anche l'ora che spesso la segue (es. «alle 10.32.15»).
    static func parse(stem: String) -> (date: Date?, rest: String, after: String) {
        let ns = stem as NSString
        // Formato nuovo (1.10.5): «AAAA-MM Descrizione …» con la data in testa. Tutto quello che segue è la descrizione.
        if let m = leadingMonth.firstMatch(in: stem, range: NSRange(location: 0, length: ns.length)),
           let y = Int(ns.substring(with: m.range(at: 1))), let mo = Int(ns.substring(with: m.range(at: 2))),
           (1990...(Calendar.current.component(.year, from: Date()) + 1)).contains(y),
           let date = Calendar.current.date(from: DateComponents(year: y, month: mo, day: 1)) {
            let rest = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
            // Numero finale di una serie («2024-03 Foto 2»): resta in fondo, fuori dalla descrizione.
            if let r = rest.range(of: #"\s\d{1,3}$"#, options: .regularExpression) {
                return (date, String(rest[..<r.lowerBound]), rest[r].trimmingCharacters(in: .whitespaces))
            }
            return (date, rest, "")
        }
        for (re, order) in dateRegexes {
            guard let m = re.firstMatch(in: stem, range: NSRange(location: 0, length: ns.length)) else { continue }
            var y = Int(ns.substring(with: m.range(at: order[0]))) ?? 0
            let mo = Int(ns.substring(with: m.range(at: order[1]))) ?? 0
            let d = Int(ns.substring(with: m.range(at: order[2]))) ?? 1
            if y < 100 { y += 2000 }
            let thisYear = Calendar.current.component(.year, from: Date())
            guard (1990...(thisYear + 1)).contains(y),
                  let date = Calendar.current.date(from: DateComponents(year: y, month: mo, day: d)),
                  Calendar.current.component(.day, from: date) == d else { continue }
            // Nomi già nel formato «… AAAA-MM parola»: la parola dopo la data resta dopo la data.
            if re === dateRegexes.last?.0 {
                let before = ns.substring(to: m.range.location)
                let after = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
                return (date, before, after)
            }
            var rest = ns.replacingCharacters(in: m.range, with: " ")
            // Ora subito dopo la data: «at 10.32.15», «alle 10:32», «_103215»
            rest = rest.replacingOccurrences(of: #"\s(at|alle|ore)\s+\d{1,2}[.:]\d{2}([.:]\d{2})?"#, with: " ", options: [.regularExpression, .caseInsensitive])
            rest = rest.replacingOccurrences(of: #"(?<=[\s_-])\d{6}(?!\d)"#, with: " ", options: .regularExpression)
            return (date, rest, "")
        }
        return (nil, stem, "")
    }

    /// Data di scatto delle foto o di creazione dei PDF (letta senza modificare il file).
    static func embeddedDate(_ url: URL, ext: String? = nil) -> Date? {
        let ext = ext ?? url.pathExtension.lowercased()
        if ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "dng", "cr2", "nef", "arw"].contains(ext) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                  let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return f.date(from: s)
        }
        if ext == "pdf", let doc = PDFDocument(url: url),
           let d = doc.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date,
           Calendar.current.component(.year, from: d) >= 1990 {
            return d
        }
        return nil
    }

    // MARK: Tipo dal contenuto

    /// Riconosce il tipo di un file senza estensione dai primi byte (solo lettura).
    /// Solo tipi sicuri e inconfondibili; altrimenti nil e il file non si tocca.
    static func sniffExtension(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: 64), data.count >= 12 else { return nil }
        let b = [UInt8](data)
        func ascii(_ r: Range<Int>) -> String { r.upperBound <= b.count ? String(decoding: b[r], as: UTF8.self) : "" }
        // Fax eFax e scansioni PaperMaster Pro: intestazione chiusa e poi JPEG (Converti li trasforma in PDF).
        if Converter.isFaxContainer(b) { return "efx" }
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return "jpg" }
        if b[0...3] == [0x89, 0x50, 0x4E, 0x47] { return "png" }
        if ascii(0..<4) == "%PDF" { return "pdf" }
        if ascii(0..<4) == "GIF8" { return "gif" }
        if b[0...3] == [0x49, 0x49, 0x2A, 0x00] || b[0...3] == [0x4D, 0x4D, 0x00, 0x2A] { return "tiff" }
        if ascii(0..<4) == "RIFF" && ascii(8..<12) == "WEBP" { return "webp" }
        if ascii(0..<5) == "{\\rtf" { return "rtf" }
        if b[0...3] == [0xD0, 0xCF, 0x11, 0xE0] { return oleKind(url) }
        if b[0...3] == [0x50, 0x4B, 0x03, 0x04] { return zipKind(url, head: b) }
        if ascii(4..<8) == "ftyp" {
            let brand = ascii(8..<12).lowercased()
            if ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"].contains(brand) { return "heic" }
            if brand == "avif" { return "avif" }
            if brand == "qt  " { return "mov" }
            if brand == "m4a " { return "m4a" }
            if ["isom", "iso2", "mp41", "mp42", "avc1", "m4v ", "3gp4", "3gp5"].contains(brand) { return "mp4" }
        }
        return nil
    }

    /// Documento Office/OpenDocument dentro uno zip (docx, xlsx, pptx, odt…), altrimenti «zip».
    static func zipKind(_ url: URL, head: [UInt8]) -> String {
        // OpenDocument: il primo file dello zip è «mimetype» con il tipo scritto in chiaro.
        let h = String(decoding: head, as: UTF8.self)
        if h.contains("mimetype") {
            if let d = try? FileHandle(forReadingFrom: url), let more = try? d.read(upToCount: 120) {
                try? d.close()
                let t = String(decoding: more, as: UTF8.self)
                if t.contains("opendocument.text") { return "odt" }
                if t.contains("opendocument.spreadsheet") { return "ods" }
                if t.contains("opendocument.presentation") { return "odp" }
            }
        }
        guard let all = try? Data(contentsOf: url, options: .mappedIfSafe) else { return "zip" }
        // I nomi dei file interni stanno all'inizio (intestazioni) e alla fine (indice): basta guardare lì.
        let mb = 2_000_000
        let parts = all.count <= 2 * mb ? [all] : [all.prefix(mb), all.suffix(mb)]
        func has(_ s: String) -> Bool { parts.contains { $0.range(of: Data(s.utf8)) != nil } }
        if has("word/document.xml") { return "docx" }
        if has("xl/workbook.xml") { return "xlsx" }
        if has("ppt/presentation.xml") { return "pptx" }
        return "zip"
    }

    /// Vecchi file Office (Word 97-2003, Excel, PowerPoint): si riconoscono dal nome dei flussi interni.
    static func oleKind(_ url: URL) -> String? {
        guard let all = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let data = all.prefix(8_000_000)
        func has(_ s: String) -> Bool { data.range(of: s.data(using: .utf16LittleEndian)!) != nil }
        if has("WordDocument") { return "doc" }
        if has("Workbook") || has("Book") { return "xls" }
        if has("PowerPoint Document") { return "ppt" }
        return nil
    }

    // MARK: Descrizione

    /// Nomi generici di fotocamere, scanner e schermate, sostituiti da una parola chiara.
    private static let genericNames: [(String, String)] = [
        (#"^(img|dsc|dscn|dscf|pxl|mvimg|photo|foto|image|immagine|whatsapp image|p(?=\d{6,}))(?=[\s\d-]|$)"#, "Foto"),
        (#"^(vid|mov|video|whatsapp video)(?=[\s\d-]|$)"#, "Video"),
        (#"^(screenshot|schermata|istantanea|screen shot|cleanshot)(?=[\s\d-]|$)"#, "Schermata"),
        (#"^(scan|scansione|scanned|doc|document|documento|untitled|senza titolo|file)(?=[\s\d-]|$)"#, ""),
        (#"^(audio|registrazione|nuova registrazione|new recording|voice)(?=[\s\d-]|$)"#, "Registrazione"),
    ]

    static func kindWord(_ ext: String) -> String {
        switch Organizer.kindName(ext) {
        case "Immagini": return "Foto"
        case "Video": return "Video"
        case "Audio": return "Registrazione"
        case "Fogli di calcolo": return "Foglio di calcolo"
        case "Presentazioni": return "Presentazione"
        case "Archivi": return "Archivio"
        default: return "Documento"
        }
    }

    /// Ripulisce la parte descrittiva del nome: via «Copia di», «(1)», trattini bassi, numeri di fotocamera.
    static func describe(_ raw: String, ext: String) -> String {
        var s = raw.precomposedStringWithCanonicalMapping
        s = s.replacingOccurrences(of: "%20", with: " ")
        s = s.replacingOccurrences(of: #"[_+]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^\s*(copia di|copy of|kopie von)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s*[-–]?\s*(copia|copy)(\s*\d+)?\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(\s*\(\d{1,3}\))+\s*$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–.,;_"))
        for (pattern, word) in genericNames {
            if s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                let rest = s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"^[\d\s\-–.]+"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                let base = word.isEmpty ? kindWord(ext) : word
                s = rest.isEmpty ? base : base + " " + rest
                break
            }
        }
        // Solo numeri o lettere a caso (es. «8F3A21C0»): meglio una parola chiara.
        if s.isEmpty || s.range(of: #"^[\d\s\-–.]+$"#, options: .regularExpression) != nil
            || s.range(of: #"^[0-9A-Fa-f-]{12,}$"#, options: .regularExpression) != nil {
            s = kindWord(ext)
        }
        // TUTTO MAIUSCOLO o tutto minuscolo → solo la prima lettera maiuscola.
        if s.count > 4 && (s == s.uppercased() || s == s.lowercased()) {
            s = s.lowercased()
        }
        s = s.prefix(1).uppercased() + s.dropFirst()
        return clean(s)
    }

    // MARK: Ente (azienda, ufficio, persona)

    /// Aziende ed enti riconosciuti dal nome del file o dalla prima pagina del PDF (nome scritto come va mostrato).
    static let knownEntities: [String] = [
        "Enel", "A2A", "Hera", "Iren", "Edison", "Plenitude", "Eni", "Acea", "Sorgenia", "Italgas", "Illumia",
        "TIM", "Vodafone", "WindTre", "Iliad", "Fastweb", "Sky", "Netflix", "Spotify", "Disney+",
        "Amazon", "Apple", "Google", "Microsoft", "PayPal", "Satispay", "eBay", "Zalando", "IKEA",
        "Poste Italiane", "Intesa Sanpaolo", "UniCredit", "BPER", "Banco BPM", "Fineco", "Mediolanum", "Credem",
        "Monte dei Paschi", "BNL", "N26", "Revolut", "Hype", "American Express", "Nexi",
        "Agenzia delle Entrate", "INPS", "INAIL", "ACI", "Motorizzazione", "Comune", "ASL", "ASP",
        "Generali", "Allianz", "UnipolSai", "AXA", "Zurich", "Reale Mutua", "Prima Assicurazioni",
        "Trenitalia", "Italo", "Ryanair", "easyJet", "ITA Airways", "Booking", "Airbnb", "Telepass", "Autostrade",
        "Amway", "N21", "Aruba", "Register", "Fiscozen",
    ]

    static func findEnte(in text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let t = text.replacingOccurrences(of: "_", with: " ")
        let range = NSRange(location: 0, length: (t as NSString).length)
        for (e, re) in enteRegexes where re.firstMatch(in: t, range: range) != nil { return e }
        return nil
    }

    /// Le espressioni degli enti, preparate una volta sola (1.10.4): ricompilarle per ogni file
    /// faceva durare minuti la lettura di una cartella con 1.700 file.
    private static let enteRegexes: [(String, NSRegularExpression)] = knownEntities.compactMap { e in
        let pattern = "(?<![\\p{L}\\d])" + NSRegularExpression.escapedPattern(for: e) + "(?![\\p{L}\\d])"
        // Le sigle corte (TIM, ACI, ASL…) solo se scritte in maiuscolo, per non confonderle con parole comuni.
        let opts: NSRegularExpression.Options = e.count <= 3 && e == e.uppercased() ? [] : [.caseInsensitive]
        return (try? NSRegularExpression(pattern: pattern, options: opts)).map { (e, $0) }
    }

    static func removeEnte(_ e: String, from desc: String, ext: String) -> String {
        let pattern = "(?<![\\p{L}\\d])" + NSRegularExpression.escapedPattern(for: e) + "(?![\\p{L}\\d])"
        var d = desc.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        d = d.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–.,;"))
        if d.isEmpty { return kindWord(ext) }
        return d.prefix(1).uppercased() + d.dropFirst()
    }

    /// Toglie i caratteri che il Finder non accetta e accorcia i nomi troppo lunghi.
    // MARK: Cartelle (1.8.0)

    /// Nome di cartella pulito: niente / : né caratteri invisibili, niente punto iniziale (cartella nascosta).
    static func cleanFolder(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        t = t.components(separatedBy: .controlCharacters).joined()
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        while t.hasPrefix(".") { t.removeFirst() }
        if t.count > 100 { t = String(t.prefix(100)).trimmingCharacters(in: .whitespaces) }
        return t
    }

    static let maxFolders = 3000

    /// Le sottocartelle (tutte con «Anche le sottocartelle», altrimenti solo il primo livello).
    /// Saltate: pacchetti, progetti, cartelle protette, nascoste e solo-iCloud. Legge soltanto.
    static func collectFolders(root: URL, recursive: Bool) -> [(url: URL, rel: String)] {
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        var out: [(url: URL, rel: String)] = []
        var queue = [root]
        while !queue.isEmpty, out.count < maxFolders {
            let dir = queue.removeFirst()
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
                                                      options: [.skipsHiddenFiles])) ?? []
            for u in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                guard v?.isDirectory == true, v?.isPackage != true, v?.isSymbolicLink != true else { continue }
                if Safety.isProtected(u) || isProject(u) { continue }
                let path = u.standardizedFileURL.path
                guard path.hasPrefix(rootPath + "/") else { continue }
                out.append((url: u, rel: String(path.dropFirst(rootPath.count + 1))))
                if recursive { queue.append(u) }
            }
        }
        return out
    }

    /// Rinomina le cartelle dalla più profonda alla meno profonda (così i percorsi restano validi).
    /// Mai sovrascrivere: se il nome c'è già la cartella resta com'è. Una riga in Cronologia per cartella.
    static func applyFolders(_ list: [(url: URL, newName: String)], operationID: UUID) -> CleanupResult {
        let fm = FileManager.default
        var result = CleanupResult()
        let date = Date()
        // Ordine stabile: a pari profondità vale l'ordine dell'elenco.
        let ordered = list.enumerated().sorted { a, b in
            let da = a.element.url.pathComponents.count, db = b.element.url.pathComponents.count
            return da != db ? da > db : a.offset < b.offset
        }.map { $0.element }
        for f in ordered {
            let item = CleanupItem(url: f.url, size: 0, category: .largeFile, reason: f.newName)
            let name = cleanFolder(f.newName)
            guard !name.isEmpty, name != f.url.lastPathComponent else { continue }
            if Safety.isProtected(f.url) || refusal(forRoot: f.url) != nil || refusal(forRoot: f.url.deletingLastPathComponent()) != nil
                || OrgFolder.allCases.contains(where: { $0.url.standardizedFileURL.path == f.url.standardizedFileURL.path }) {
                result.failed.append(FailedItem(item: item, reason: "Cartella protetta")); continue
            }
            guard fm.fileExists(atPath: f.url.path) else {
                result.failed.append(FailedItem(item: item, reason: "La cartella non c'è più")); continue
            }
            let dest = f.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
            // Solo maiuscole/minuscole diverse: sul Mac è la stessa cartella, serve un passaggio intermedio.
            let caseOnly = dest.path.lowercased() == f.url.path.lowercased()
            if fm.fileExists(atPath: dest.path) && !caseOnly {
                result.failed.append(FailedItem(item: item, reason: "C'è già una cartella «\(name)»: usa «Unisci cartelle» in Organizza")); continue
            }
            do {
                if caseOnly {
                    let tmp = f.url.deletingLastPathComponent().appendingPathComponent(".neatnik-\(UUID().uuidString)")
                    try fm.moveItem(at: f.url, to: tmp)
                    do { try fm.moveItem(at: tmp, to: dest) } catch { try? fm.moveItem(at: tmp, to: f.url); throw error }
                } else {
                    try fm.moveItem(at: f.url, to: dest)
                }
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: dest.path, size: 0, category: "Rinomina cartella"))
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        return result
    }

    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        t = t.components(separatedBy: .controlCharacters).joined()
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        if t.count > 80 { t = String(t.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return t
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let monthFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    static let yearFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy"
        return f
    }()

    static func compose(_ f: RenFile, style: NameStyle) -> String { style.compose(f.parts) }

    /// «[Ente] AAAA-MM Descrizione dopo.ext» (senza ente: niente parentesi; senza data: «[Ente] Descrizione»).
    /// Fino alla 1.10.4 era «[Ente] Descrizione AAAA-MM dopo»: quei nomi si riconoscono ancora e si convertono.
    /// Chi ha scelto un altro stile (NameStyle) ha gli stessi pezzi in un altro ordine.
    static func composeName(_ p: RenParts, style: NameStyle = .current) -> String { style.compose(p) }

    /// Proposta locale del nome nuovo per un file di Organizza (stesse regole di Rinomina).
    /// nil = file da non rinominare (codice, font, installer, tipo sconosciuto senza estensione).
    /// `finalExt`: l'estensione del file che nascerà (Converti e Comprimi), se diversa da quella di adesso.
    static func localParts(for url: URL, modified: Date?, style: NameStyle = .current, finalExt: String? = nil) -> RenParts? {
        var addedExt = ""
        if realExt(url).isEmpty {
            guard let sniffed = sniffExtension(url) else { return nil }
            addedExt = sniffed
        }
        let ext = addedExt.isEmpty ? realExt(url) : addedExt
        if ["Codice", "Font", "Installer"].contains(Organizer.kindName(ext)) { return nil }
        var stem = addedExt.isEmpty ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        var bracketEnte: String?
        if let r = stem.range(of: #"^\s*\[[^\]]+\]\s*"#, options: .regularExpression) {
            bracketEnte = clean(String(stem[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[] ")))
            stem = String(stem[r.upperBound...])
        }
        let split = style.split(stem: stem, ext: ext)
        if bracketEnte == nil { bracketEnte = split?.ente }
        let parsed = split.map { (date: $0.date, rest: $0.rest, after: $0.after) } ?? parse(stem: stem)
        var date = parsed.date
        var origin = LocalNaming.DateOrigin.name
        if date == nil { date = embeddedDate(url, ext: ext); origin = date == nil ? .file : .inside }
        if date == nil {
            let v = try? url.resourceValues(forKeys: [.creationDateKey])
            date = [v?.creationDate, modified].compactMap { $0 }.min()
        }
        let out = finalExt?.lowercased() ?? ext
        var desc = describe(parsed.rest, ext: out)
        var ente = bracketEnte ?? NamingPrefs.shared.learnedEnte(in: stem) ?? findEnte(in: stem)
        if ente == nil && ext == "pdf" { ente = findEnte(in: Organizer.excerpt(for: url, maxChars: 1200, ext: ext)) }
        if let e = ente { desc = removeEnte(e, from: desc, ext: out) }
        let parts = RenParts(desc: desc, ente: ente ?? "", date: date, dopo: clean(parsed.after), ext: out, precisione: split?.precisione)
        guard LocalNaming.active else { return parts }
        return LocalNaming.improve(parts, date: origin, text: LocalNaming.text(url, ext: ext, style: style), style: style).parts
    }

    /// Data scritta da Claude: «AAAA-MM-GG» oppure «AAAA-MM».
    /// "data": "" (o "senza") nella proposta di Claude = nome senza data (es. i libri: la data era solo quella del download).
    static func wantsNoDate(_ s: String?) -> Bool {
        guard let s = s?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return s.isEmpty || s == "senza" || s == "nessuna"
    }

    static func parseDay(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        guard let d = dayFormat.date(from: s) ?? monthFormat.date(from: s) else { return nil }
        let y = Calendar.current.component(.year, from: d)
        return (1990...(Calendar.current.component(.year, from: Date()) + 1)).contains(y) ? d : nil
    }

    /// «Bolletta 2024-07.pdf», 2 → «Bolletta 2024-07 2.pdf».
    static func numbered(_ name: String, _ n: Int) -> String {
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
    }

    /// Chiave per confrontare i nomi come fa macOS (maiuscole e accenti scritti in modi diversi sono lo stesso nome).
    static func nameKey(_ n: String) -> String { n.precomposedStringWithCanonicalMapping.lowercased() }

    /// Calcola i nuovi nomi. Se più file della stessa cartella prendono lo stesso nome, li numera tutti
    /// in ordine di data: « 1», « 2», « 3»… Se il nome è già di un file che resta com'è, si parte da « 2».
    static func assignNames(_ files: inout [RenFile], style: NameStyle) {
        let fm = FileManager.default
        var taken: [String: Set<String>] = [:]   // cartella → nomi occupati da file che restano
        let renaming = Set(files.filter { $0.include }.map { $0.url.path.lowercased() })
        var wanted: [Int: String] = [:]
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for i in files.indices {
            let dir = files[i].url.deletingLastPathComponent().path
            if taken[dir] == nil {
                let existing = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
                taken[dir] = Set(existing.filter { !renaming.contains((dir as NSString).appendingPathComponent($0).lowercased()) }.map(nameKey))
            }
            guard files[i].include else {
                taken[dir]?.insert(nameKey(files[i].name)); files[i].newName = files[i].name; continue
            }
            let w = compose(files[i], style: style)
            wanted[i] = w
            let g = dir + "\u{1}" + nameKey(w)
            if groups[g] == nil { order.append(g) }
            groups[g, default: []].append(i)
        }
        // Nomi già presenti per cartella (chi resta + chi ha già il nome giusto), per riconoscere le serie «X 1», «X 2».
        // Contano anche i nomi che i file prenderanno: convertendo dal formato vecchio «Nota 2023-01» e «Nota 2023-01 2»
        // diventano «2023-01 Nota» e «2023-01 Nota 2», e il primo deve diventare «2023-01 Nota 1».
        var present = taken
        for g in order {
            guard let idx = groups[g], idx.count == 1, let i = idx.first, let w = wanted[i] else { continue }
            present[files[i].url.deletingLastPathComponent().path, default: []].insert(nameKey(w))
        }
        func series(_ dir: String, _ w: String) -> Bool {
            present[dir]?.contains(nameKey(numbered(w, 1))) == true || present[dir]?.contains(nameKey(numbered(w, 2))) == true
        }
        // Prima i file che hanno già il nome giusto (es. «X 1», «X 2» di un giro precedente): tengono il loro.
        // Un «X» senza numero accanto a «X 2» invece diventa «X 1».
        var done = Set<String>()
        for g in order {
            guard let idx = groups[g], idx.count == 1, let i = idx.first, let w = wanted[i],
                  nameKey(w) == nameKey(files[i].name) else { continue }
            let dir = files[i].url.deletingLastPathComponent().path
            if series(dir, w) { continue }
            taken[dir]?.insert(nameKey(w))
            files[i].newName = w
            done.insert(g)
        }
        for g in order where !done.contains(g) {
            guard let idx = groups[g], let first = idx.first, let w = wanted[first] else { continue }
            let dir = files[first].url.deletingLastPathComponent().path
            let sorted = idx.sorted {
                (files[$0].date ?? .distantFuture, files[$0].name) < (files[$1].date ?? .distantFuture, files[$1].name)
            }
            // Il nome senza numero è di un file che resta com'è: lui vale come «1», gli altri partono da «2».
            let clash = taken[dir]?.contains(nameKey(w)) == true
            if sorted.count == 1 && !clash && !series(dir, w) {
                taken[dir]?.insert(nameKey(w)); files[first].newName = w; continue
            }
            var n = clash ? 2 : 1
            for i in sorted {
                var c = numbered(w, n)
                while taken[dir]?.contains(nameKey(c)) == true { n += 1; c = numbered(w, n) }
                taken[dir]?.insert(nameKey(c))
                files[i].newName = c
                n += 1
            }
        }
    }

    // MARK: Rinomina (con registro, si annulla da Cronologia)

    static func apply(_ files: [RenFile], operationID: UUID, progress: (Int, String) -> Void) -> CleanupResult {
        let fm = FileManager.default
        var result = CleanupResult()
        let date = Date()
        // Scambi di numero (es. «X 2» → «X 1» mentre «X 1» → «X 2»): chi deve prendere un nome ancora occupato
        // da un altro file di questo giro passa prima da un nome temporaneo, così nessuno prende « (2)».
        let batch = Set(files.filter { !$0.unchanged }.map { $0.url.path.lowercased() })
        var parked: [URL: URL] = [:]   // originale → temporaneo
        for f in files where !f.unchanged {
            let dest = f.url.deletingLastPathComponent().appendingPathComponent(f.newName).path.lowercased()
            guard dest != f.url.path.lowercased(), batch.contains(dest) else { continue }
            let tmp = f.url.deletingLastPathComponent().appendingPathComponent(".neatnik-\(UUID().uuidString)")
            if (try? fm.moveItem(at: f.url, to: tmp)) != nil { parked[f.url] = tmp }
        }
        // Prima chi libera i nomi, poi chi era parcheggiato.
        let sequence = files.indices.filter { parked[files[$0].url] == nil } + files.indices.filter { parked[files[$0].url] != nil }
        for (step, i) in sequence.enumerated() {
            let f = files[i]
            progress(step, f.name)
            let item = CleanupItem(url: f.url, size: f.size, category: .largeFile, reason: f.newName)
            if let tmp = parked[f.url] {
                let dest = Organizer.uniqueDestination(f.url.deletingLastPathComponent(), name: f.newName)
                do {
                    try fm.moveItem(at: tmp, to: dest)
                    result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                                 trashPath: dest.path, size: f.size, category: "Rinomina"))
                } catch {
                    if !fm.fileExists(atPath: f.url.path) { try? fm.moveItem(at: tmp, to: f.url) }
                    result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
                }
                continue
            }
            guard !f.unchanged else { continue }
            if Safety.isProtected(f.url) || refusal(forRoot: f.url.deletingLastPathComponent()) != nil {
                result.failed.append(FailedItem(item: item, reason: "Cartella protetta")); continue
            }
            guard fm.fileExists(atPath: f.url.path) else {
                result.failed.append(FailedItem(item: item, reason: "Il file non c'è più")); continue
            }
            let dir = f.url.deletingLastPathComponent()
            var dest = dir.appendingPathComponent(f.newName)
            let caseOnly = dest.path.lowercased() == f.url.path.lowercased()
            if !caseOnly && fm.fileExists(atPath: dest.path) { dest = Organizer.uniqueDestination(dir, name: f.newName) }
            do {
                if caseOnly {
                    // Solo maiuscole/minuscole: passo da un nome temporaneo, altrimenti macOS non lo cambia.
                    let tmp = dir.appendingPathComponent(".neatnik-\(UUID().uuidString)")
                    try fm.moveItem(at: f.url, to: tmp)
                    do { try fm.moveItem(at: tmp, to: dest) } catch { try? fm.moveItem(at: tmp, to: f.url); throw error }
                } else {
                    try fm.moveItem(at: f.url, to: dest)
                }
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: dest.path, size: f.size, category: "Rinomina"))
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        return result
    }
}
