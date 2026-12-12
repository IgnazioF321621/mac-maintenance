import Foundation
import AppKit
import Darwin

/// Un gruppo di file simili (es. "x.pdf" e "x (1).pdf", "CV_v2" e "CV_finale").
/// `keep` è l'id del file da tenere; nil = tienili tutti. Gli altri vanno nel Cestino (annullabile).
struct SimilarGroup: Identifiable {
    let id: Int
    var members: [Int]          // id dei file (OrgFile.id)
    var keep: Int?
    var reason: String
    var byClaude = false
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
    static func collect(log: [LogEntry]) -> Organizer.Collected {
        var out = Organizer.Collected()
        var seen = Set<String>()
        var files: [OrgFile] = []
        for f in OrgFolder.sources {
            let c = Organizer.collect(in: f.url)
            out.skippedCloud += c.skippedCloud
            out.skippedOther += c.skippedOther
            for var file in c.files where seen.insert(file.url.standardizedFileURL.path).inserted {
                file.rel = rel(file.url)
                files.append(file)
            }
        }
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
            if Safety.isCloudOnly(url, values: v) { out.skippedCloud += 1; continue }
            let kind = Organizer.kindName(url.pathExtension)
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
            a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame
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
            out.append(SimilarGroup(id: out.count, members: members.map { $0.id }, keep: suggestedKeep(members),
                                    reason: "Stesso nome, con numeri o parole di versione diverse"))
        }
        func first(_ g: SimilarGroup) -> String { files.first { $0.id == g.members[0] }?.name ?? "" }
        out.sort { first($0).localizedStandardCompare(first($1)) == .orderedAscending }
        for i in out.indices { out[i] = SimilarGroup(id: i, members: out[i].members, keep: out[i].keep, reason: out[i].reason) }
        return out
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
        if Safety.isCloudOnly(file.url) { return "File solo in iCloud" }
        return nil
    }

    static func destinationDir(_ f: OrgFile) -> URL {
        destination.appendingPathComponent(f.macro, isDirectory: true).appendingPathComponent(f.mini, isDirectory: true)
    }

    /// Sposta i file in Documenti/<macro>/<mini>. Unisce le cartelle con lo stesso nome,
    /// non sovrascrive mai (rinomina con " (2)"), e mette nel Cestino le cartelle rimaste vuote
    /// in Download e Scrivania. Ogni spostamento è annotato come "Riordino".
    static func apply(_ files: [OrgFile], operationID: UUID, progress: (Int, String) -> Void) -> CleanupResult {
        let fm = FileManager.default
        var result = CleanupResult()
        let date = Date()
        var touchedDirs = Set<URL>()
        for (i, f) in files.enumerated() {
            progress(i, f.name)
            let item = CleanupItem(url: f.url, size: f.size, category: .largeFile, reason: "\(f.macro) / \(f.mini)")
            if let reason = refusalReason(f) {
                result.failed.append(FailedItem(item: item, reason: reason)); continue
            }
            let dir = destinationDir(f)
            if f.url.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path { continue } // già al suo posto
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = Organizer.uniqueDestination(dir, name: f.name)
                try fm.moveItem(at: f.url, to: dest)
                result.moved.append(LogEntry(operationID: operationID, date: date, originalPath: f.url.path,
                                             trashPath: dest.path, size: f.size, category: "Riordino"))
                touchedDirs.insert(f.url.deletingLastPathComponent().standardizedFileURL)
            } catch {
                result.failed.append(FailedItem(item: item, reason: error.localizedDescription))
            }
        }
        removeEmptyDirs(touchedDirs)
        return result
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
        var f = OrgFile(id: newID, url: url, size: size, modified: modified, kind: kind, excerpt: excerpt,
                        macro: macro, mini: mini, include: include, byClaude: byClaude)
        f.rel = rel
        return f
    }
}
