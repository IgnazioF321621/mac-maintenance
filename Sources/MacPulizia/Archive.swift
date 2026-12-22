import Foundation
import AppKit
import Darwin
import CryptoKit

/// Un gruppo di file simili (es. "x.pdf" e "x (1).pdf", "CV_v2" e "CV_finale").
/// `keep` è l'id del file da tenere; nil = tienili tutti. Gli altri vanno nel Cestino (annullabile).
struct SimilarGroup: Identifiable {
    let id: Int
    var members: [Int]          // id dei file (OrgFile.id)
    var keep: Int?
    var reason: String
    var byClaude = false
}

/// Una cartella già esistente al primo livello di Download o Scrivania.
/// - smista: i suoi file vanno ognuno nel proprio argomento (cartelle "per argomento" semplici);
/// - intera: la cartella si sposta tutta in Documenti/<macro>/<mini>, con le sue sottocartelle.
struct OrgDir: Identifiable {
    enum Mode: String { case split = "smista", whole = "intera" }
    let id: Int
    let url: URL
    let rel: String
    var fileCount: Int
    var size: Int64
    var subdirs: [String]
    var samples: [String]
    /// Si può smistare file per file (al massimo un livello di sottocartelle e non troppi file).
    var splittable: Bool
    /// Troppi file: si lascia dov'è.
    var tooBig: Bool
    var mode: Mode
    var macro: String
    var mini: String
    var include = true
    var byClaude = false

    var name: String { url.lastPathComponent }
}

/// Archivio unico: Documenti diventa l'unico archivio con un solo albero di argomenti;
/// Download e Scrivania sono "caselle di arrivo" da svuotare.
enum Archive {
    static var destination: URL { OrgFolder.documents.url }

    /// Nome leggibile della cartella di partenza ("Download", "Scrivania", "Documenti").
    static func rel(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        for f in OrgFolder.sources {
            let root = f.url.standardizedFileURL.path
            if path.hasPrefix(root + "/") { return f.rawValue + String(path.dropFirst(root.count)) }
        }
        return Fmt.shortPath(url)
    }

    /// La cartella sorgente (tra le tre) che contiene il percorso, se c'è.
    static func sourceRoot(of url: URL) -> URL? {
        let path = url.standardizedFileURL.path
        return OrgFolder.sources.map { $0.url.standardizedFileURL }.first { path.hasPrefix($0.path + "/") }
    }

    // MARK: Raccolta (sola lettura)

    /// File sparsi delle tre cartelle + file messi nelle cartelle per argomento dai riordini
    /// precedenti in Download e Scrivania (presi dal registro, così non si toccano cartelle create da te).
    static func collect(log: [LogEntry], keepRecentDays: Int = 0) -> Organizer.Collected {
        var out = Organizer.Collected()
        var seen = Set<String>()
        var files: [OrgFile] = []
        for f in OrgFolder.sources {
            // I file appena arrivati restano in Download e Scrivania (non in Documenti, che è l'archivio).
            let c = Organizer.collect(in: f.url, keepRecentDays: f == .documents ? 0 : keepRecentDays)
            out.skippedCloud += c.skippedCloud
            out.cloudURLs += c.cloudURLs
            out.skippedOther += c.skippedOther
            out.skippedRecent += c.skippedRecent
            for var file in c.files where seen.insert(file.url.standardizedFileURL.path).inserted {
                file.rel = rel(file.url)
                files.append(file)
            }
        }
        // Cartelle già esistenti in Download e Scrivania.
        var dirs: [OrgDir] = []
        for inbox in [OrgFolder.downloads, OrgFolder.desktop] {
            for d in topLevelDirs(inbox.url) {
                scanDir(d, id: dirs.count, seen: &seen, files: &files, dirs: &dirs, out: &out)
            }
        }
        out.dirs = dirs
        // Cartelle per argomento create dai riordini precedenti fuori da Documenti.
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                         .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        let inboxes = [OrgFolder.downloads.url, OrgFolder.desktop.url].map { $0.standardizedFileURL.path }
        for e in log where e.category == "Riordino" && !e.restored {
            let url = URL(fileURLWithPath: e.trashPath)
            let path = url.standardizedFileURL.path
            guard inboxes.contains(where: { path.hasPrefix($0 + "/") }),
                  seen.insert(path).inserted else { continue }
            let v = try? url.resourceValues(forKeys: keys)
            guard v?.isRegularFile == true else { continue }     // non c'è più o è cambiato
            if Safety.isProtected(url) { out.skippedOther += 1; continue }
            if Safety.isCloudOnly(url, values: v) { out.skippedCloud += 1; out.cloudURLs.append(url); continue }
            let kind = Organizer.kindName(of: url)
            // Proposta locale: l'argomento in cui il file si trova già.
            let r = rel(url).split(separator: "/").map(String.init)
            var macro: String, mini: String
            if r.count == 4 { macro = r[1]; mini = r[2] } else {
                let t = Organizer.localTopic(name: url.deletingPathExtension().lastPathComponent, kind: kind,
                                             modified: v?.contentModificationDate)
                macro = t.macro; mini = t.mini
            }
            files.append(OrgFile(id: 0, url: url, size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate,
                                 kind: kind, macro: macro, mini: mini, rel: rel(url)))
        }
        // Se in Documenti c'è già un argomento con lo stesso nome, la proposta locale lo riusa.
        let topics = existingTopics()
        for i in files.indices { (files[i].macro, files[i].mini) = matchExisting(files[i].macro, files[i].mini, topics) }
        files.sort { $0.rel.localizedStandardCompare($1.rel) == .orderedAscending }
        for i in files.indices { files[i] = files[i].withID(i) }
        out.files = files
        return out
    }

    static let maxDirFiles = 5000
    static let maxSplitFiles = 300

    static func topLevelDirs(_ root: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        return ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? [])
            .filter {
                let v = try? $0.resourceValues(forKeys: Set(keys))
                return v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true && !Safety.isProtected($0)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Legge (senza aprire i file) il contenuto di una cartella esistente e prepara la proposta locale.
    static func scanDir(_ d: URL, id: Int, seen: inout Set<String>, files: inout [OrgFile], dirs: inout [OrgDir],
                        out: inout Organizer.Collected) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
                                      .fileSizeKey, .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let en = FileManager.default.enumerator(at: d, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
        let base = d.standardizedFileURL.pathComponents.count
        var found: [OrgFile] = []
        var subdirs = Set<String>()
        var maxDepth = 0, size: Int64 = 0, count = 0, tooBig = false
        let recent = Date().addingTimeInterval(-Renamer.busySeconds)
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let comps = Array(u.standardizedFileURL.pathComponents.dropFirst(base))
            if v?.isDirectory == true && v?.isPackage != true {
                maxDepth = max(maxDepth, comps.count)
                if comps.count == 1 { subdirs.insert(comps[0]) }
                continue
            }
            count += 1
            if count > maxDirFiles { tooBig = true; break }
            guard v?.isRegularFile == true, v?.isSymbolicLink != true, v?.isAliasFile != true,
                  !Organizer.skipNames.contains(u.lastPathComponent),
                  !Organizer.skipExtensions.contains(u.pathExtension.lowercased()), !Safety.isProtected(u) else {
                out.skippedOther += 1; continue
            }
            if Safety.isCloudOnly(u, values: v) { out.skippedCloud += 1; out.cloudURLs.append(u); continue }
            if let m = v?.contentModificationDate, m > recent { out.skippedOther += 1; continue }
            let path = u.standardizedFileURL.path
            guard !seen.contains(path) else { continue }
            let kind = Organizer.kindName(of: u)
            let sub = comps.dropLast().joined(separator: "/")
            var f = OrgFile(id: 0, url: u, size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate,
                            kind: kind, macro: d.lastPathComponent, mini: comps.count > 1 ? comps[0] : "Vari", rel: rel(u))
            f.dirID = id
            f.sub = sub
            size += f.size
            found.append(f)
        }
        let splittable = !tooBig && maxDepth <= 1 && found.count <= maxSplitFiles
        let samples = found.prefix(15).map { $0.sub.isEmpty ? $0.name : $0.sub + "/" + $0.name }
        let dir = OrgDir(id: id, url: d, rel: rel(d), fileCount: found.count, size: size,
                         subdirs: subdirs.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                         samples: Array(samples), splittable: splittable, tooBig: tooBig,
                         mode: splittable ? .split : .whole, macro: "Da smistare", mini: cleanName(d.lastPathComponent),
                         include: !tooBig)
        dirs.append(dir)
        if tooBig { return }     // si lascia tutta dov'è
        for f in found { seen.insert(f.url.standardizedFileURL.path); files.append(f) }
    }

    /// Il file come verrà spostato: se la sua cartella si sposta intera prende l'argomento della cartella
    /// e conserva le sottocartelle; altrimenti va direttamente in <macro>/<mini>.
    static func effective(_ f: OrgFile, dirs: [OrgDir]) -> OrgFile {
        var e = f
        if let id = f.dirID, let d = dirs.first(where: { $0.id == id }), d.mode == .whole {
            e.macro = d.macro; e.mini = d.mini; e.include = f.include && d.include
        } else if f.dirID != nil {
            e.sub = ""
        }
        return e
    }

    static func cleanName(_ s: String) -> String { Organizer.cleanTopic(s, fallback: "Cartella") }

    /// Le sottocartelle (due livelli) già presenti in Documenti: macro → [mini].
    static func existingTopics() -> [String: [String]] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        func subdirs(_ u: URL) -> [String] {
            ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? [])
                .filter {
                    let v = try? $0.resourceValues(forKeys: Set(keys))
                    return v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true
                }
                .map { $0.lastPathComponent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        var out: [String: [String]] = [:]
        for macro in subdirs(destination) where !Safety.isProtected(destination.appendingPathComponent(macro)) {
            out[macro] = subdirs(destination.appendingPathComponent(macro))
        }
        return out
    }

    /// Riusa il nome di un argomento esistente se cambia solo per maiuscole/accenti.
    static func matchExisting(_ macro: String, _ mini: String, _ topics: [String: [String]]) -> (String, String) {
        func same(_ a: String, _ b: String) -> Bool {
            // Anche se una cartella ha uno spazio in più all'inizio o alla fine (es. «eBike »).
            a.trimmingCharacters(in: .whitespaces).compare(b.trimmingCharacters(in: .whitespaces),
                                                           options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame
        }
        guard let m = topics.keys.first(where: { same($0, macro) }) else { return (macro, mini) }
        let n = topics[m]?.first(where: { same($0, mini) }) ?? mini
        return (m, n)
    }

    static var documentsInICloud: Bool {
        (try? destination.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    // MARK: File simili (regole locali)

    static let versionWords: Set<String> = ["copia", "copy", "finale", "final", "def", "definitivo", "definitiva",
                                            "ultimo", "ultima", "ok", "bozza", "draft", "nuovo", "new", "old", "vecchio"]

    /// Chiave di confronto: nome senza " (1)", "copia", "_v2", "finale", ecc.
    static func similarityKey(_ name: String) -> String {
        var s = (name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        var changed = true
        while changed {
            changed = false
            let patterns = [#"\s*\(\d+\)$"#, #"[\s_\-]+(v|ver|rev|versione)\s*\d+$"#]
            for p in patterns {
                if let r = s.range(of: p, options: .regularExpression) { s.removeSubrange(r); changed = true }
            }
            let parts = s.split(whereSeparator: { $0 == " " || $0 == "_" || $0 == "-" })
            if parts.count > 1, let last = parts.last, versionWords.contains(String(last)) {
                s = String(s[..<last.startIndex]).trimmingCharacters(in: CharacterSet(charactersIn: " _-"))
                changed = true
            }
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " _-."))
    }

    static func localSimilar(_ files: [OrgFile]) -> [SimilarGroup] {
        let groups = Dictionary(grouping: files) { f -> String in
            let k = similarityKey(f.name)
            return k.count < 2 ? "" : k + "|" + f.kind
        }
        var out: [SimilarGroup] = []
        for (key, members) in groups where !key.isEmpty && members.count > 1 {
            // Di norma si tengono tutti: un nome simile non vuol dire stesso contenuto.
            // Solo se sono copie identiche (stessi byte, SHA-256) se ne propone una da tenere.
            let same = identical(members)
            out.append(SimilarGroup(id: out.count, members: members.map { $0.id }, keep: same ? suggestedKeep(members) : nil,
                                    reason: same ? "Copie identiche (stesso contenuto, byte per byte)"
                                                 : "Stesso nome, con numeri o parole di versione diverse: il contenuto è diverso"))
        }
        func first(_ g: SimilarGroup) -> String { files.first { $0.id == g.members[0] }?.name ?? "" }
        out.sort { first($0).localizedStandardCompare(first($1)) == .orderedAscending }
        for i in out.indices { out[i] = SimilarGroup(id: i, members: out[i].members, keep: out[i].keep, reason: out[i].reason) }
        return out
    }

    /// Vero solo se tutti i file hanno la stessa dimensione e lo stesso SHA-256.
    static func identical(_ members: [OrgFile]) -> Bool {
        guard members.count > 1, Set(members.map { $0.size }).count == 1 else { return false }
        let hashes = members.map { contentHash($0.url) }
        guard !hashes.contains(where: { $0 == nil }) else { return false }
        return Set(hashes).count == 1
    }

    static func contentHash(_ url: URL) -> String? {
        if Safety.isCloudOnly(url) { return nil }
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let d: Data?
            do { d = try h.read(upToCount: 1 << 20) } catch { return nil }
            guard let d, !d.isEmpty else { break }
            hasher.update(data: d)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Suggerimento: il più recente (di solito la versione buona); a parità, il più grande.
    static func suggestedKeep(_ members: [OrgFile]) -> Int? {
        members.max { a, b in
            let da = a.modified ?? .distantPast, db = b.modified ?? .distantPast
            return da == db ? a.size < b.size : da < db
        }?.id
    }

    // MARK: Spostamento in Documenti (annullabile)

    static func refusalReason(_ file: OrgFile) -> String? {
        guard sourceRoot(of: file.url) != nil else { return "Il file non è in Download, Scrivania o Documenti" }
        let comps = file.url.standardizedFileURL.pathComponents
        if comps.contains("..") { return "Percorso non valido" }
        var st = stat()
        if lstat(file.url.path, &st) != 0 { return "Il file non esiste più" }
        if (st.st_mode & S_IFMT) != S_IFREG { return "Non è un file normale" }
        if Safety.isProtected(file.url) { return "Elemento protetto" }
        if CloudFetch.stillCloud(file.url) { return "è ancora solo su iCloud" }
        return nil
    }

    /// Documenti/<macro>/<mini>, più le sottocartelle originali se il file fa parte di una cartella spostata intera
    /// (in quel caso `sub` è già impostato dal modello; per i file smistati è vuoto).
    static func destinationDir(_ f: OrgFile) -> URL {
        Organizer.destinationDir(f, dest: destination)
    }

    /// Sposta i file in Documenti/<macro>/<mini>. Unisce le cartelle con lo stesso nome,
    /// non sovrascrive mai (rinomina con " (2)"), e mette nel Cestino le cartelle rimaste vuote
    /// in Download e Scrivania. Ogni spostamento è annotato come "Riordino".
    static func apply(_ files: [OrgFile], operationID: UUID, progress: (Int, String) -> Void) -> CleanupResult {
        var result = CleanupResult()
        let date = Date()
        var touchedDirs = Set<URL>()
        for (i, f) in files.enumerated() {
            progress(i, f.name)
            let item = CleanupItem(url: f.url, size: f.size, category: .largeFile, reason: f.place)
            if let reason = refusalReason(f) {
                result.failed.append(FailedItem(item: item, reason: reason)); continue
            }
            let dir = destinationDir(f)
            do {
                // nil = già al suo posto, con il suo nome.
                guard let dest = try Organizer.place(f, in: dir) else { continue }
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: dest.path, size: f.size, category: "Riordino"))
                touchedDirs.insert(f.url.deletingLastPathComponent().standardizedFileURL)
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        removeEmptyDirs(touchedDirs)
        // Le cartelle esistenti ora vuote (anche con sottocartelle vuote) vanno nel Cestino.
        let inboxes = [OrgFolder.downloads.url, OrgFolder.desktop.url].map { $0.standardizedFileURL }
        var tops = Set<URL>()
        for d in touchedDirs {
            for ib in inboxes where d.path.hasPrefix(ib.path + "/") {
                let first = d.path.dropFirst(ib.path.count + 1).split(separator: "/").first.map(String.init) ?? ""
                if !first.isEmpty { tops.insert(ib.appendingPathComponent(first, isDirectory: true)) }
            }
        }
        for t in tops { trashIfEmptyTree(t) }
        return result
    }

    /// Vero se nella cartella (e sotto) non c'è nessun file, a parte .DS_Store / .localized.
    static func isEmptyTree(_ d: URL) -> Bool {
        guard let en = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return false }
        for case let u as URL in en {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            if u.lastPathComponent == ".DS_Store" || u.lastPathComponent == ".localized" { continue }
            return false
        }
        return true
    }

    /// Mette nel Cestino una cartella di Download/Scrivania (mai la cartella principale) se non contiene più file.
    @discardableResult
    static func trashIfEmptyTree(_ d: URL) -> Bool {
        let path = d.standardizedFileURL.path
        let inboxes = [OrgFolder.downloads.url, OrgFolder.desktop.url].map { $0.standardizedFileURL.path }
        guard inboxes.contains(where: { path.hasPrefix($0 + "/") }), isEmptyTree(d) else { return false }
        return (try? FileManager.default.trashItem(at: d, resultingItemURL: nil)) != nil
    }

    /// Mette nel Cestino le sottocartelle di Download/Scrivania rimaste vuote (mai le cartelle principali).
    /// Il ripristino le ricrea da solo.
    @discardableResult
    static func removeEmptyDirs(_ dirs: Set<URL>) -> Int {
        var removed = 0
        let fm = FileManager.default
        let inboxes = [OrgFolder.downloads.url, OrgFolder.desktop.url].map { $0.standardizedFileURL.path }
        var queue = Array(dirs)
        var done = Set<String>()
        while let d = queue.popLast() {
            let path = d.standardizedFileURL.path
            guard done.insert(path).inserted,
                  inboxes.contains(where: { path.hasPrefix($0 + "/") }) else { continue }
            let visible = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let all = (try? fm.contentsOfDirectory(atPath: path)) ?? ["?"]
            guard visible.isEmpty, all.allSatisfy({ $0 == ".DS_Store" || $0 == ".localized" }) else { continue }
            if (try? fm.trashItem(at: d, resultingItemURL: nil)) != nil {
                removed += 1
                queue.append(d.deletingLastPathComponent())
            }
        }
        return removed
    }
}

extension OrgFile {
    func withID(_ newID: Int) -> OrgFile {
        var f = self
        f.id = newID
        return f
    }
}
