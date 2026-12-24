import Foundation
import PDFKit
import Darwin

/// Le cartelle che si possono riordinare (solo i file al loro primo livello).
enum OrgFolder: String, CaseIterable, Identifiable {
    case downloads = "Download"
    case desktop = "Scrivania"
    case documents = "Documenti"
    /// Archivio unico: Download, Scrivania e Documenti finiscono in Documenti/<macro>/<mini>.
    case all = "Tutte"

    var id: String { rawValue }

    /// Le tre cartelle reali (senza l'archivio unico).
    static let sources: [OrgFolder] = [.downloads, .desktop, .documents]

    var label: String { self == .all ? "Tutte → Documenti" : rawValue }

    var url: URL {
        let home = Safety.home
        switch self {
        case .downloads: return home.appendingPathComponent("Downloads")
        case .desktop: return home.appendingPathComponent("Desktop")
        case .documents, .all: return home.appendingPathComponent("Documents")
        }
    }
}

struct OrgFile: Identifiable {
    var id: Int
    let url: URL
    let size: Int64
    let modified: Date?
    let kind: String
    var excerpt: String = ""
    var macro: String
    var mini: String
    var include = true
    var byClaude = false
    /// Percorso relativo mostrato nell'archivio unico, es. "Download/Casa/Bollette/x.pdf".
    var rel = ""
    /// Cartella esistente (di Download o Scrivania) a cui appartiene il file, se c'è.
    var dirID: Int? = nil
    /// Sottocartelle dentro quella cartella (es. "2024/Marzo"), conservate quando la cartella si sposta intera.
    var sub = ""
    /// Riordino + Rinomina: le parti del nome nuovo («[Ente] AAAA-MM Descrizione dopo»).
    var ren: RenParts? = nil
    /// Nome nuovo (vuoto = resta com'è).
    var newName = ""
    /// Il nome nuovo è stato scritto a mano: non si ricalcola.
    var nameEdited = false
    /// Nome della regola personale che ha deciso la cartella, se c'è.
    var rule: String? = nil
    /// Spostato a mano nell'anteprima: le regole e Claude non lo cambiano più.
    var manual = false
    /// La sottocartella «Video» l'ha messa la regola automatica (5+ video nella stessa cartella).
    var autoVideo = false

    var name: String { url.lastPathComponent }
    var display: String { rel.isEmpty ? name : rel }
    /// Il nome che avrà dopo lo spostamento.
    var targetName: String { newName.isEmpty ? name : newName }
    var renamed: Bool { !newName.isEmpty && newName != name }
    /// «Macro › Mini» (senza mini se il file va direttamente nella macro).
    var place: String { mini.isEmpty ? macro : "\(macro) › \(mini)" }

    /// Ricalcola il nome nuovo dalle sue parti (se non è stato scritto a mano).
    mutating func refreshName(enabled: Bool) {
        guard !nameEdited else { return }
        if enabled, let r = ren { newName = Renamer.composeName(r) } else { newName = "" }
    }
}

/// Le parti del nome nuovo, come in Rinomina.
struct RenParts {
    var desc: String
    var ente: String
    var date: Date?
    var dopo: String
    /// Estensione finale (minuscola); per i file senza estensione, quella riconosciuta dal contenuto.
    var ext: String
    /// Quanto si sa della data: da «2026-03» non si inventa il giorno (nil = giorno intero).
    var precisione: NameStyle.DateFormat? = nil
}

enum Organizer {
    /// Massimo di file per un riordino (cartella scelta con le sottocartelle).
    static let maxFiles = 8000
    static let skipExtensions: Set<String> = ["crdownload", "part", "download", "tmp", "partial", "opdownload"]
    static let skipNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    /// Cartella dove finiscono i file di servizio dello scanner (Ignazio la butta via in un colpo solo).
    static let junkFolder = "Da eliminare"

    /// File di servizio di scanner e Windows, che non servono a nessuno (1.8.1):
    /// MaxDesk*.ini/.ini2, PP11Thumbs*.ptn/.ptn2 (anche già rinominati, es. «MaxDesk 2008-01.ini»), Thumbs.db, desktop.ini.
    static func isScannerJunk(_ url: URL) -> Bool {
        let n = url.lastPathComponent.lowercased()
        if n == "thumbs.db" || n == "ehthumbs.db" || n == "desktop.ini" { return true }
        return n.range(of: #"^(maxdesk.*\.ini2?|pp\d*thumbs.*\.ptn2?)$"#, options: .regularExpression) != nil
    }

    // MARK: Raccolta (sola lettura)

    struct Collected {
        var files: [OrgFile] = []
        var skippedCloud = 0
        /// I file saltati perché solo su iCloud (1.10: si scaricano da soli prima di procedere).
        var cloudURLs: [URL] = []
        var skippedOther = 0
        var dirs: [OrgDir] = []
        /// File arrivati da poco, lasciati dove sono (come la cartella «Recenti» di Sparkle).
        var skippedRecent = 0
        var tooMany = false
    }

    static let fileKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                             .isAliasFileKey, .fileSizeKey, .contentModificationDateKey,
                                             .addedToDirectoryDateKey, .creationDateKey,
                                             .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    /// Vero se il file è arrivato nella cartella negli ultimi `days` giorni (0 = mai).
    static func isRecent(_ v: URLResourceValues?, days: Int) -> Bool {
        guard days > 0 else { return false }
        let added = v?.addedToDirectoryDate ?? v?.creationDate ?? v?.contentModificationDate
        guard let added else { return false }
        return added > Date().addingTimeInterval(-Double(days) * 86_400)
    }

    static func collect(in folder: URL, keepRecentDays: Int = 0) -> Collected {
        var out = Collected()
        let keys = fileKeys
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])) ?? []
        let recent = Date().addingTimeInterval(-Renamer.busySeconds)
        var nextID = 0
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let v = try? url.resourceValues(forKeys: Set(keys))
            // Le cartelle esistenti restano dove sono: si riordinano solo i file sparsi.
            guard v?.isRegularFile == true, v?.isPackage != true,
                  v?.isSymbolicLink != true, v?.isAliasFile != true else { continue }
            if skipNames.contains(url.lastPathComponent) || skipExtensions.contains(url.pathExtension.lowercased()) {
                out.skippedOther += 1; continue
            }
            if Safety.isProtected(url) { out.skippedOther += 1; continue }
            if Safety.isCloudOnly(url, values: v) { out.skippedCloud += 1; out.cloudURLs.append(url); continue }
            if let m = v?.contentModificationDate, m > recent { out.skippedOther += 1; continue } // forse in uso
            if isRecent(v, days: keepRecentDays) { out.skippedRecent += 1; continue }
            let kind = kindName(of: url)
            let local = localTopic(name: Renamer.stem(url), kind: kind,
                                   modified: v?.contentModificationDate)
            out.files.append(OrgFile(id: nextID, url: url, size: Int64(v?.fileSize ?? 0),
                                     modified: v?.contentModificationDate, kind: kind,
                                     macro: local.macro, mini: local.mini))
            nextID += 1
        }
        return out
    }

    /// Una cartella scelta da te (es. Documenti › 7. PERSONALE › Banche).
    /// - recursive false: solo i file sparsi al primo livello;
    /// - recursive true: anche quelli nelle sottocartelle (salta i progetti, al massimo 3000 file).
    ///   Se la destinazione è la cartella stessa, la proposta iniziale è «dove si trova già».
    static func collectCustom(root: URL, recursive: Bool, inside: Bool, keepRecentDays: Int = 0) -> Collected {
        guard recursive else {
            var c = collect(in: root, keepRecentDays: keepRecentDays)
            for i in c.files.indices { c.files[i].rel = c.files[i].name }
            return c
        }
        var out = Collected()
        let fm = FileManager.default
        let keys = fileKeys
        let recent = Date().addingTimeInterval(-Renamer.busySeconds)
        let rootPath = root.standardizedFileURL.path
        var queue = [root]
        var nextID = 0
        while !queue.isEmpty {
            let dir = queue.removeFirst()
            if dir != root && Renamer.isProject(dir) { out.skippedOther += 1; continue }
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            for url in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let v = try? url.resourceValues(forKeys: Set(keys))
                if v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true {
                    if !Safety.isProtected(url) { queue.append(url) }
                    continue
                }
                guard v?.isRegularFile == true, v?.isPackage != true, v?.isSymbolicLink != true, v?.isAliasFile != true else { continue }
                if skipNames.contains(url.lastPathComponent) || skipExtensions.contains(url.pathExtension.lowercased()) {
                    out.skippedOther += 1; continue
                }
                if Safety.isProtected(url) { out.skippedOther += 1; continue }
                if Safety.isCloudOnly(url, values: v) { out.skippedCloud += 1; out.cloudURLs.append(url); continue }
                if let m = v?.contentModificationDate, m > recent { out.skippedOther += 1; continue }
                if isRecent(v, days: keepRecentDays) { out.skippedRecent += 1; continue }
                if out.files.count >= maxFiles { out.tooMany = true; return out }
                let path = url.standardizedFileURL.path
                let rel = path.hasPrefix(rootPath + "/") ? String(path.dropFirst(rootPath.count + 1)) : url.lastPathComponent
                let comps = rel.split(separator: "/").map(String.init)
                let kind = kindName(of: url)
                var macro: String, mini: String, sub = ""
                if inside && comps.count >= 3 {
                    macro = comps[0]; mini = comps[1]; sub = comps[2..<(comps.count - 1)].joined(separator: "/")
                } else if inside && comps.count == 2 {
                    macro = comps[0]; mini = ""
                } else {
                    let t = localTopic(name: url.deletingPathExtension().lastPathComponent, kind: kind, modified: v?.contentModificationDate)
                    macro = t.macro; mini = t.mini
                }
                var f = OrgFile(id: nextID, url: url, size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate,
                                kind: kind, macro: macro, mini: mini, rel: rel)
                f.sub = sub
                out.files.append(f)
                nextID += 1
            }
        }
        return out
    }

    /// Le sottocartelle (due livelli) già presenti in una cartella: macro → [mini].
    static func existingTopics(in root: URL) -> [String: [String]] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        func subdirs(_ u: URL) -> [String] {
            ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? [])
                .filter {
                    let v = try? $0.resourceValues(forKeys: Set(keys))
                    return v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true && !Safety.isProtected($0)
                }
                .map { $0.lastPathComponent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        var out: [String: [String]] = [:]
        for macro in subdirs(root) where !Renamer.isProject(root.appendingPathComponent(macro)) {
            out[macro] = subdirs(root.appendingPathComponent(macro))
        }
        return out
    }

    // MARK: Regole locali (sempre attive, niente esce dal Mac)

    /// Il tipo del file; senza estensione vera (es. «Assegno_21.02») si guarda il contenuto.
    /// Da chiamare solo su file già scaricati (leggere un file solo-iCloud lo scaricherebbe).
    static func kindName(of url: URL) -> String {
        let e = Renamer.realExt(url)
        return kindName(e.isEmpty ? (Renamer.sniffExtension(url) ?? "") : e)
    }

    static func kindName(_ ext: String) -> String {
        switch ext.lowercased() {
        case "pdf", "doc", "docx", "pages", "txt", "rtf", "md", "odt", "efx", "jfx": return "Documenti"
        case "xls", "xlsx", "numbers", "csv", "ods": return "Fogli di calcolo"
        case "ppt", "pptx", "key", "odp": return "Presentazioni"
        case "jpg", "jpeg", "png", "heic", "gif", "tiff", "tif", "webp", "bmp", "svg", "raw", "dng": return "Immagini"
        case "mov", "mp4", "m4v", "avi", "mkv", "webm": return "Video"
        case "mp3", "m4a", "wav", "aac", "flac", "aiff", "ogg": return "Audio"
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz": return "Archivi"
        case "dmg", "pkg", "mpkg", "xip", "iso": return "Installer"
        case "swift", "py", "js", "ts", "html", "css", "json", "xml", "sh", "java", "c", "cpp", "h", "rb", "go", "yml", "yaml": return "Codice"
        case "eml", "msg", "vcf", "ics": return "Email e contatti"
        case "ttf", "otf", "woff", "woff2": return "Font"
        default: return "Altro"
        }
    }

    /// Parole chiave nel nome → (macro, mini). Le parole brevi devono combaciare per intero.
    static let keywordRules: [(stems: [String], exact: [String], macro: String, mini: String)] = [
        (["fattur", "invoice"], [], "Amministrazione", "Fatture"),
        (["ricevut", "receipt", "scontrin"], [], "Amministrazione", "Ricevute"),
        (["contratt", "contract"], [], "Amministrazione", "Contratti"),
        (["bollett", "enel", "a2a", "hera", "iren"], [], "Casa", "Bollette"),
        (["estratto", "bonifico", "banca", "bank", "statement"], [], "Finanze", "Banca"),
        (["preventiv", "quotation"], [], "Lavoro", "Preventivi"),
        (["curriculum", "resume"], ["cv"], "Personale", "Curriculum"),
        (["screenshot", "istantanea", "schermata"], [], "Immagini", "Screenshot"),
        (["biglietto", "boarding", "prenotazion", "booking", "itinerar", "ticket"], [], "Viaggi", "Biglietti e prenotazioni"),
        (["referto", "ricetta", "analisi", "medic"], [], "Salute", "Documenti medici"),
        (["730", "cud", "f24", "tasse", "imu", "dichiarazion"], [], "Finanze", "Tasse"),
    ]

    static func localTopic(name: String, kind: String, modified: Date?) -> (macro: String, mini: String) {
        if let plan = NamingPrefs.shared.plan { return plan.place(name: name, kind: kind, modified: modified) }
        let tokens = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        for rule in keywordRules {
            let hit = tokens.contains { t in rule.exact.contains(t) || rule.stems.contains(where: { t.hasPrefix($0) }) }
            if hit { return (rule.macro, rule.mini) }
        }
        let year = modified.map { String(Calendar.current.component(.year, from: $0)) } ?? "Senza data"
        return (kind, year)
    }

    // MARK: Estratto del contenuto (solo per la modalità Claude)

    static let textExtensions: Set<String> = ["txt", "md", "csv", "json", "html", "xml", "rtf", "yml", "yaml", "log"]

    /// ocr: legge anche le scansioni (immagini e PDF senza testo) col riconoscimento del testo di macOS.
    static func excerpt(for url: URL, maxChars: Int = 300, ext: String? = nil, ocr: Bool = false) -> String {
        if Safety.isCloudOnly(url) { return "" }
        var ext = ext ?? Renamer.realExt(url)
        // Senza estensione: si guarda dentro (es. un Word salvato senza «.docx»).
        if ext.isEmpty, let k = Renamer.sniffExtension(url) { ext = k }
        var raw = ""
        if ext == "pdf" {
            let page = PDFDocument(url: url)?.page(at: 0)
            raw = page?.string ?? ""
            if ocr, let page, raw.filter({ $0.isLetter || $0.isNumber }).count < 20 { raw = OCR.text(of: page) }
        } else if textExtensions.contains(ext), let h = try? FileHandle(forReadingFrom: url) {
            defer { try? h.close() }
            let data = (try? h.read(upToCount: 4096)) ?? Data()
            raw = String(decoding: data, as: UTF8.self)
        } else if Converter.docExts.contains(ext), ext != "webarchive" {
            // Word, RTF, OpenDocument: si legge il testo (sul Mac, senza aprire Word).
            raw = String((Converter.readDocument(url, ext: ext)?.string ?? "").prefix(4000))
        } else if ocr, OCR.imageExts.contains(ext) || ext.isEmpty {
            raw = OCR.text(ofImageAt: url)
        }
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(maxChars))
    }

    /// Gli estratti di tanti file insieme, in parallelo, con l'avanzamento (le scansioni con l'OCR richiedono 1-2 secondi l'una).
    static func excerpts(_ items: [(URL, String?)], ocr: Bool, progress: ((Int, Int) -> Void)? = nil) -> [String] {
        final class Box: @unchecked Sendable { var out: [String]; var done = 0; let lock = NSLock(); init(_ n: Int) { out = Array(repeating: "", count: n) } }
        let n = items.count, box = Box(n)
        // 1.8.2: i file già letti (stesso percorso, peso e data) non si rileggono: dopo «Apri» sugli zip,
        // o esportando di nuovo, si leggono solo quelli nuovi.
        let keys = items.map { ExcerptCache.key($0.0, ext: $0.1, ocr: ocr) }
        let cached = ExcerptCache.shared.get(keys)
        var todo: [Int] = []
        for i in 0..<n { if let c = cached[i] { box.out[i] = c; box.done += 1 } else { todo.append(i) } }
        if box.done > 0 { progress?(box.done, n) }
        DispatchQueue.concurrentPerform(iterations: todo.count) { k in
            let i = todo[k]
            let e = autoreleasepool { excerpt(for: items[i].0, ext: items[i].1, ocr: ocr) }
            box.lock.lock(); box.out[i] = e; box.done += 1; let d = box.done; box.lock.unlock()
            if d % 5 == 0 || d == n { progress?(d, n) }
        }
        ExcerptCache.shared.put(todo.compactMap { i in keys[i].map { ($0, box.out[i]) } })
        return box.out
    }

    // MARK: Regole automatiche di Ignazio (1.10)

    /// Solo l'iniziale maiuscola: «Bollette Luce» e «BOLLETTE LUCE» → «Bollette luce».
    /// Restano come sono: le cartelle numerate («3. BUSINESS»), le parole con maiuscole in mezzo (eSpring, iCloud),
    /// le parole in `keep` (nomi di enti e persone) e le sigle: fino a 3 lettere (FIN, XS) o tra `knownAcronyms`
    /// (INPS, CONI, AMWAY…). «SPEECH» → «Speech», «FATTURE EMESSE» → «Fatture emesse».
    ///
    /// Nomi propri (Ignazio, 2026-12-20): restano con l'iniziale maiuscola i nomi di persona (elenco `firstNames`
    /// e il cognome che li segue: «Isabella Sammito») e le parole che il dizionario non conosce (`isCommon` dice
    /// false): «AMWAY» → «Amway», «Corsi SAMMITO» → «Corsi Sammito», mentre «SPEECH» → «Speech» solo se è la prima
    /// parola. Senza `isCommon` (nessun dizionario) ogni parola dopo la prima è considerata comune.
    static func sentenceCase(_ name: String, keep: Set<String> = [], isCommon: ((String) -> Bool)? = nil) -> String {
        let t = name.trimmingCharacters(in: .whitespaces)
        if t.range(of: #"^\d+[.)]?\s"#, options: .regularExpression) != nil { return name }
        let keepFolded = Set(keep.map { OrgRules.fold($0) })
        var words = t.components(separatedBy: " ")
        var first = true
        var afterName = false
        func cap(_ s: String) -> String { let l = s.lowercased(); return l.prefix(1).uppercased() + l.dropFirst() }
        for i in words.indices {
            let w = words[i]
            let letters = w.filter { $0.isLetter }
            guard !letters.isEmpty else { continue }
            defer { first = false }
            if keepFolded.contains(OrgRules.fold(w)) { continue }
            let chars = Array(letters)
            let allUpper = letters.allSatisfy { $0.isUppercase }
            // eSpring, iCloud, McDonald: maiuscola dopo una minuscola → è un marchio.
            let mixed = zip(chars, chars.dropFirst()).contains { $0.0.isLowercase && $0.1.isUppercase }
            if mixed { continue }
            // Parole TUTTE MAIUSCOLE: restano solo le sigle brevi (FIN, XS) e quelle conosciute (INPS, AMWAY);
            // le altre («SPEECH», «BOLLETTE») prendono solo l'iniziale maiuscola (Ignazio, 2026-12-20).
            // Iniziale puntata di un nome («Wayne W. Dyer»): resta com'è, e il cognome che segue anche.
            if letters.count == 1 && allUpper { afterName = true; continue }
            if smallWords.contains(String(letters).lowercased()) { words[i] = first ? cap(w) : w.lowercased(); continue }
            if allUpper && (letters.count <= 3 || knownAcronyms.contains(String(letters))) { continue }
            let folded = OrgRules.fold(String(letters))
            // Nome di persona («Isabella») e il cognome subito dopo («Sammito»): iniziale maiuscola.
            if firstNames.contains(folded) { words[i] = cap(w); afterName = true; continue }
            if afterName && (chars.first?.isUppercase ?? false) { words[i] = cap(w); afterName = false; continue }
            afterName = false
            // Parola che il dizionario non conosce (Amway, Sammito, Ragusa…): è un nome proprio.
            if let isCommon, letters.count > 1, !isCommon(String(letters).lowercased()) {
                words[i] = cap(w)
                // Dopo un nome proprio con l'iniziale maiuscola, anche la parola maiuscola che segue è un nome
                // («Napoleon Hill», «Brian Tracy»).
                afterName = chars.first?.isUppercase ?? false
                continue
            }
            words[i] = first ? cap(w) : w.lowercased()
        }
        return words.joined(separator: " ")
    }

    /// Sigle che restano maiuscole anche dentro un nome tutto in maiuscolo («FATTURE INPS» → «Fatture INPS»).
    static let knownAcronyms: Set<String> = ["INPS", "INAIL", "CONI", "BAPR", "ACSI", "UISP", "IRPEF", "TARI", "TASI", "IMU",
                                             "ENEL", "SIAE", "CAAF", "ASL", "ASD", "SSD", "CUD", "UNILAV", "ISEE", "IBAN",
                                             "BNL", "BPER", "UBI", "ING", "TIM", "RAI", "SKY", "FIN", "CSEN", "AICS"]

    /// Articoli e preposizioni: in maiuscolo non sono sigle («5° GIF DI MUSCOLAZIONE» → «5° GIF di muscolazione»).
    static let smallWords: Set<String> = ["di", "da", "del", "dei", "dal", "e", "ed", "il", "la", "lo", "le", "gli", "i", "un",
                                          "in", "con", "per", "su", "tra", "fra", "a", "al", "ai", "o", "nel", "sul", "ad"]

    /// Nomi di persona comuni: con il cognome che li segue tengono l'iniziale maiuscola.
    static let firstNames: Set<String> = Set("""
    alessandro alessandra alberto alberta andrea angelo angela anna antonio antonella arianna aurora barbara beatrice \
    carlo carla carmela carmelo caterina chiara claudio claudia concetta corrado cristina cristian daniele daniela \
    davide debora domenico elena elisa elisabetta emanuele emanuela emma enrico enza fabio fabrizio federico federica \
    filippo francesco francesca franco gabriele gaetano giacomo gianluca gianni giorgio giorgia giovanni giovanna \
    giulia giulio giuseppe giuseppina giusy grazia ignazio ilaria irene isabella laura lorenzo luca lucia luigi luisa \
    marco marcello maria mario marta martina massimo matteo maurizio michele michela nicola nicoletta paola paolo \
    pietro raffaele riccardo roberto roberta rosa rosario salvatore samuele sara serena sergio silvia simona simone \
    sofia stefano stefania teresa tiziana tommaso valentina valerio vincenzo veronica vittoria
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// Cartelle che contengono persone, fornitori o enti: lì i nomi propri restano come sono.
    static let peopleParents: Set<String> = ["collaboratori", "atleti", "fornitori", "clienti", "persone", "famiglia",
                                             "contatti", "soci", "dipendenti", "allievi", "enti"]

    /// Con 5 o più video nella stessa cartella (non personale) insieme ad altri file, vanno nella sottocartella «Video».
    static let videoThreshold = 5
    static func isImageFolder(_ name: String) -> Bool {
        let f = OrgRules.fold(name)
        return f.contains("immagin") || f.contains("foto") || f.contains("image")
    }
    static func isVideoFolder(_ name: String) -> Bool {
        let f = OrgRules.fold(name)
        return f.contains("video") || f.contains("filmat") || f.contains("film")
    }

    static func cleanTopic(_ s: String, fallback: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: "..", with: ".")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if t.count > 40 { t = String(t.prefix(40)).trimmingCharacters(in: .whitespaces) }
        return t.isEmpty ? fallback : t
    }

    // MARK: Spostamento (annullabile dalla Cronologia)

    static func refusalReason(_ file: OrgFile, root: URL) -> String? {
        refusalReason(file, source: root, dest: root, recursive: false)
    }

    /// Controlli prima di spostare: cartelle consentite, file ancora al suo posto, niente di protetto o solo in iCloud.
    static func refusalReason(_ file: OrgFile, source: URL, dest: URL, recursive: Bool) -> String? {
        let rootPath = source.standardizedFileURL.path
        if Renamer.refusal(forRoot: source) != nil || Renamer.refusal(forRoot: dest) != nil { return "Cartella non consentita" }
        if !ExternalDisk.sameDisk(source, dest) { return "La cartella di arrivo è su un altro disco" }
        let filePath = file.url.standardizedFileURL.path
        if file.url.standardizedFileURL.pathComponents.contains("..") { return "Percorso non valido" }
        if recursive {
            guard filePath.hasPrefix(rootPath + "/") else { return "Il file non è più nella cartella" }
        } else {
            guard file.url.deletingLastPathComponent().standardizedFileURL.path == rootPath else {
                return "Il file non è più nella cartella"
            }
        }
        var st = stat()
        if lstat(file.url.path, &st) != 0 { return "Il file non esiste più" }
        if (st.st_mode & S_IFMT) != S_IFREG { return "Non è un file normale" }
        if Safety.isProtected(file.url) { return "Elemento protetto" }
        if CloudFetch.stillCloud(file.url) { return "è ancora solo su iCloud" }
        return nil
    }

    /// <dest>/<macro>/<mini>/<sub…> (mini vuoto = direttamente nella macro).
    /// "2008/05_mag" ripulito: niente "..", niente ":" e parti vuote tolte.
    static func cleanSub(_ s: String) -> String {
        s.split(separator: "/").map { cleanTopic(String($0), fallback: "") }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }.joined(separator: "/")
    }

    /// Le cartelle del percorso a partire dal primo anno (es. «Pagamenti/2009/03/x.pdf» → «2009/03»).
    static func yearTail(_ rel: String) -> String {
        let dirs = rel.split(separator: "/").dropLast().map(String.init)
        guard let k = dirs.firstIndex(where: { $0.range(of: #"^(19|20)\d\d$"#, options: .regularExpression) != nil }) else { return "" }
        return cleanSub(dirs[k...].joined(separator: "/"))
    }

    /// Toglie dall'inizio della sottocartella i nomi già usati da macro/mini (niente «Compensi/2004/2004»).
    static func trimSub(_ sub: String, macro: String, mini: String) -> String {
        func same(_ a: String, _ b: String) -> Bool {
            a.trimmingCharacters(in: .whitespaces).compare(b.trimmingCharacters(in: .whitespaces),
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame
        }
        var comps = sub.split(separator: "/").map(String.init)
        let last = mini.isEmpty ? macro : mini
        while let c = comps.first, same(c, last) { comps.removeFirst() }
        return comps.joined(separator: "/")
    }

    static func destinationDir(_ f: OrgFile, dest: URL) -> URL {
        var d = dest.appendingPathComponent(f.macro, isDirectory: true)
        let sub = trimSub(f.sub, macro: f.macro, mini: f.mini)
        for c in ([f.mini] + sub.split(separator: "/").map(String.init)) where c != ".." && c != "." && !c.isEmpty {
            d.appendPathComponent(c, isDirectory: true)
        }
        return d
    }

    /// Sposta (ed eventualmente rinomina) un file nella cartella, senza mai sovrascrivere.
    /// Restituisce il percorso finale, oppure nil se il file era già lì con quel nome.
    static func place(_ f: OrgFile, in dir: URL) throws -> URL? {
        let fm = FileManager.default
        let sameDir = f.url.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path
        let name = f.targetName
        if sameDir && name == f.name { return nil }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let wanted = dir.appendingPathComponent(name)
        if sameDir && wanted.path.lowercased() == f.url.path.lowercased() {
            // Cambiano solo maiuscole/minuscole: passo da un nome temporaneo.
            let tmp = dir.appendingPathComponent(".neatnik-\(UUID().uuidString)")
            try fm.moveItem(at: f.url, to: tmp)
            do { try fm.moveItem(at: tmp, to: wanted) } catch { try? fm.moveItem(at: tmp, to: f.url); throw error }
            return wanted
        }
        let dest = uniqueDestination(dir, name: name)
        try fm.moveItem(at: f.url, to: dest)
        return dest
    }

    static func uniqueDestination(_ dir: URL, name: String) -> URL {
        let fm = FileManager.default
        var dest = dir.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return dest
    }

    static func apply(_ files: [OrgFile], root: URL, operationID: UUID,
                      progress: (Int, String) -> Void) -> CleanupResult {
        apply(files, source: root, dest: root, recursive: false, operationID: operationID, progress: progress)
    }

    /// Sposta i file in <dest>/<macro>/<mini>, con il nome nuovo se c'è. Ogni spostamento è annotato
    /// come «Riordino» e si annulla da Cronologia. Le sottocartelle di <source> rimaste vuote vanno nel Cestino.
    static func apply(_ files: [OrgFile], source: URL, dest: URL, recursive: Bool, operationID: UUID,
                      progress: (Int, String) -> Void) -> CleanupResult {
        var result = CleanupResult()
        let date = Date()
        var touched = Set<URL>()
        for (i, f) in files.enumerated() {
            progress(i, f.name)
            let item = CleanupItem(url: f.url, size: f.size, category: .largeFile, reason: f.place)
            if let reason = refusalReason(f, source: source, dest: dest, recursive: recursive) {
                result.failed.append(FailedItem(item: item, reason: reason)); continue
            }
            do {
                guard let final = try place(f, in: destinationDir(f, dest: dest)) else { continue }
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: final.path, size: f.size, category: "Riordino"))
                touched.insert(f.url.deletingLastPathComponent().standardizedFileURL)
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        if recursive { trashEmptyDirs(touched, within: source) }
        return result
    }

    /// Mette nel Cestino le cartelle rimaste vuote dentro `root` (mai `root` stessa). Il ripristino le ricrea.
    @discardableResult
    static func trashEmptyDirs(_ dirs: Set<URL>, within root: URL) -> Int {
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        var queue = Array(dirs)
        var done = Set<String>()
        var removed = 0
        while let d = queue.popLast() {
            let path = d.standardizedFileURL.path
            guard done.insert(path).inserted, path.hasPrefix(rootPath + "/") else { continue }
            let all = (try? fm.contentsOfDirectory(atPath: path)) ?? ["?"]
            guard all.allSatisfy({ $0 == ".DS_Store" || $0 == ".localized" || $0 == "._.DS_Store" }) else { continue }
            if (try? fm.trashItem(at: d, resultingItemURL: nil)) != nil {
                removed += 1
                queue.append(d.deletingLastPathComponent())
            }
        }
        return removed
    }
}

/// Testi già letti dai file (inizio dei PDF, OCR delle scansioni), salvati tra un'esportazione e l'altra (1.8.2).
/// Chiave: percorso + peso + data di modifica, così un file cambiato si rilegge. Solo testo, nessun file viene toccato.
final class ExcerptCache: @unchecked Sendable {
    static let shared = ExcerptCache()
    private let lock = NSLock()
    private var map: [String: String]?
    private static let maxEntries = 60_000
    static var fileURL: URL {
        Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac/estratti-letti.json")
    }

    static func key(_ url: URL, ext: String?, ocr: Bool) -> String? {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, let m = v.contentModificationDate else { return nil }
        return "\(url.standardizedFileURL.path)|\(size)|\(Int(m.timeIntervalSince1970))|\(ext ?? "")|\(ocr ? 1 : 0)"
    }

    private func loaded() -> [String: String] {
        if let map { return map }
        let m = (try? Data(contentsOf: Self.fileURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        map = m
        return m
    }

    func get(_ keys: [String?]) -> [String?] {
        lock.lock(); defer { lock.unlock() }
        let m = loaded()
        return keys.map { $0.flatMap { m[$0] } }
    }

    func put(_ pairs: [(String, String)]) {
        guard !pairs.isEmpty else { return }
        lock.lock()
        var m = loaded()
        for (k, v) in pairs { m[k] = v }
        if m.count > Self.maxEntries { m = [:]; for (k, v) in pairs { m[k] = v } }   // troppo grande: si riparte
        map = m
        let data = try? JSONEncoder().encode(m)
        lock.unlock()
        if let data {
            try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

