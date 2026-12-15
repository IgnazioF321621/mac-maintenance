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
    let id: Int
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

    var name: String { url.lastPathComponent }
    var display: String { rel.isEmpty ? name : rel }
}

enum Organizer {
    static let skipExtensions: Set<String> = ["crdownload", "part", "download", "tmp", "partial", "opdownload"]
    static let skipNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    // MARK: Raccolta (sola lettura)

    struct Collected {
        var files: [OrgFile] = []
        var skippedCloud = 0
        var skippedOther = 0
        var dirs: [OrgDir] = []
    }

    static func collect(in folder: URL) -> Collected {
        var out = Collected()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                      .isAliasFileKey, .fileSizeKey, .contentModificationDateKey,
                                      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])) ?? []
        let recent = Date().addingTimeInterval(-10 * 60)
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
            if Safety.isCloudOnly(url, values: v) { out.skippedCloud += 1; continue }
            if let m = v?.contentModificationDate, m > recent { out.skippedOther += 1; continue } // forse in uso
            let kind = kindName(url.pathExtension)
            let local = localTopic(name: url.deletingPathExtension().lastPathComponent, kind: kind,
                                   modified: v?.contentModificationDate)
            out.files.append(OrgFile(id: nextID, url: url, size: Int64(v?.fileSize ?? 0),
                                     modified: v?.contentModificationDate, kind: kind,
                                     macro: local.macro, mini: local.mini))
            nextID += 1
        }
        return out
    }

    // MARK: Regole locali (sempre attive, niente esce dal Mac)

    static func kindName(_ ext: String) -> String {
        switch ext.lowercased() {
        case "pdf", "doc", "docx", "pages", "txt", "rtf", "md", "odt": return "Documenti"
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

    static func excerpt(for url: URL, maxChars: Int = 300, ext: String? = nil) -> String {
        if Safety.isCloudOnly(url) { return "" }
        let ext = ext ?? url.pathExtension.lowercased()
        var raw = ""
        if ext == "pdf" {
            raw = PDFDocument(url: url)?.page(at: 0)?.string ?? ""
        } else if textExtensions.contains(ext), let h = try? FileHandle(forReadingFrom: url) {
            defer { try? h.close() }
            let data = (try? h.read(upToCount: 4096)) ?? Data()
            raw = String(decoding: data, as: UTF8.self)
        }
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(maxChars))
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
        let allowedRoots = OrgFolder.sources.map { $0.url.standardizedFileURL.path }
        let rootPath = root.standardizedFileURL.path
        guard allowedRoots.contains(rootPath) else { return "Cartella non consentita" }
        guard file.url.deletingLastPathComponent().standardizedFileURL.path == rootPath else {
            return "Il file non è più nella cartella"
        }
        var st = stat()
        if lstat(file.url.path, &st) != 0 { return "Il file non esiste più" }
        if Safety.isProtected(file.url) { return "Elemento protetto" }
        if Safety.isCloudOnly(file.url) { return "File solo in iCloud" }
        return nil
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
        let fm = FileManager.default
        var result = CleanupResult()
        let date = Date()
        for (i, f) in files.enumerated() {
            progress(i, f.name)
            let item = CleanupItem(url: f.url, size: f.size, category: .largeFile, reason: "\(f.macro) / \(f.mini)")
            if let reason = refusalReason(f, root: root) {
                result.failed.append(FailedItem(item: item, reason: reason)); continue
            }
            let dir = root.appendingPathComponent(f.macro, isDirectory: true)
                          .appendingPathComponent(f.mini, isDirectory: true)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = uniqueDestination(dir, name: f.name)
                try fm.moveItem(at: f.url, to: dest)
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: dest.path, size: f.size, category: "Riordino"))
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        return result
    }
}
