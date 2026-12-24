import Foundation
import CryptoKit
import Darwin

/// Motore di analisi. IMPORTANTE: legge soltanto. Non contiene alcuna
/// chiamata che cancelli, sposti, rinomini o modifichi file.
final class Scanner {
    typealias Progress = (_ phase: String, _ detail: String) -> Void

    // Soglie
    static let largeFileThreshold: Int64 = 100 * 1_024 * 1_024   // 100 MB
    static let duplicateMinSize: Int64 = 512 * 1_024             // 512 KB
    static let leftoverMinSize: Int64 = 1 * 1_024 * 1_024        // 1 MB
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]

    private let fm = FileManager.default
    private let isCancelled: () -> Bool
    private let progress: Progress
    private var lastProgress = Date.distantPast
    /// Dimensione minima per i doppioni (nelle cartelle trascinate si guardano anche i file piccoli).
    private var dupMinSize = Scanner.duplicateMinSize

    private let fileKeys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
        .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]
    private lazy var fileKeySet = Set(fileKeys)

    private final class Accumulator {
        var large: [FileEntry] = []
        var candidates: [FileEntry] = []
        var installers: [FileEntry] = []
        var files = 0
        var cloudOnly = 0
        var protectedSkipped = 0
        var unreadable = 0
        var excludedPaths: Set<String> = []
    }

    init(isCancelled: @escaping () -> Bool, progress: @escaping Progress) {
        self.isCancelled = isCancelled
        self.progress = progress
    }

    private func report(_ phase: String, _ detail: String, force: Bool = false) {
        let now = Date()
        if force || now.timeIntervalSince(lastProgress) > 0.15 {
            lastProgress = now
            progress(phase, detail)
        }
    }

    // MARK: - Analisi completa

    func run() -> ScanReport {
        let start = Date()
        var result = ScanReport()
        let acc = Accumulator()

        // 1. Cartella Inizio + iCloud Drive
        result.homeFolders = scanHome(acc)
        if isCancelled() { return result }

        // 2. File grandi
        report("File grandi", "Raccolgo le date di ultimo utilizzo…", force: true)
        var large = acc.large.sorted { $0.size > $1.size }
        if large.count > 500 { large = Array(large.prefix(500)) }
        for i in large.indices { large[i].lastUsed = Meta.lastUsed(large[i].url) }
        result.largeFiles = large
        result.installers = acc.installers.sorted { $0.size > $1.size }

        // 3. Doppioni
        result.duplicates = findDuplicates(acc.candidates)
        if isCancelled() { return result }

        // 4. App
        let (apps, systemBundleIDs) = scanApps()
        result.apps = apps
        if isCancelled() { return result }

        // 5. Cache, log, cestino, backup, residui
        scanLibrary(into: &result, apps: apps, systemBundleIDs: systemBundleIDs)

        result.filesExamined = acc.files
        result.cloudOnlySkipped = acc.cloudOnly
        result.protectedSkipped = acc.protectedSkipped
        result.unreadable = acc.unreadable
        result.duration = Date().timeIntervalSince(start)
        result.date = Date()
        report("Fatto", "", force: true)
        return result
    }

    // MARK: - Solo le cartelle trascinate (1.8.0)

    /// Doppioni e file grandi soltanto dentro le cartelle (o tra i file) indicati. Legge soltanto.
    func scanFolders(_ roots: [URL]) -> FolderScan {
        var out = FolderScan(roots: roots)
        let acc = Accumulator()
        dupMinSize = 1   // qui contano anche i file piccoli (ma non quelli vuoti)
        for root in roots {
            if isCancelled() { break }
            let v = try? root.resourceValues(forKeys: fileKeySet)
            if v?.isDirectory == true && v?.isPackage != true {
                _ = walk(root, acc: acc, label: root.lastPathComponent)
            } else if v?.isRegularFile == true || v?.isPackage == true {
                guard !Safety.isProtected(root) else { acc.protectedSkipped += 1; continue }
                if Safety.isCloudOnly(root, values: v) { acc.cloudOnly += 1; continue }
                guard v?.isRegularFile == true else { continue }
                let logical = Int64(v?.fileSize ?? 0)
                let entry = FileEntry(url: root, size: logical, modified: v?.contentModificationDate)
                acc.files += 1
                if logical >= Scanner.largeFileThreshold { acc.large.append(entry) }
                if logical >= dupMinSize { acc.candidates.append(entry) }
            }
        }
        // Un file può arrivare due volte (cartella e sua sottocartella trascinate insieme).
        var seen = Set<String>()
        acc.candidates = acc.candidates.filter { seen.insert($0.url.path).inserted }
        seen = []
        var large = acc.large.filter { seen.insert($0.url.path).inserted }.sorted { $0.size > $1.size }
        report("File grandi", "Raccolgo le date di ultimo utilizzo…", force: true)
        for i in large.indices { large[i].lastUsed = Meta.lastUsed(large[i].url) }
        out.large = large
        if !isCancelled() { out.duplicates = findDuplicates(acc.candidates) }
        out.filesExamined = acc.files
        out.cloudOnly = acc.cloudOnly
        report("Fatto", "", force: true)
        return out
    }

    // MARK: - Cartella Inizio

    private func scanHome(_ acc: Accumulator) -> [SizedItem] {
        var folders: [SizedItem] = []
        let skipNames: Set<String> = ["Library"]
        let items = (try? fm.contentsOfDirectory(at: Safety.home, includingPropertiesForKeys: fileKeys,
                                                  options: [.skipsHiddenFiles])) ?? []
        var looseFiles: Int64 = 0
        for item in items {
            if isCancelled() { break }
            if skipNames.contains(item.lastPathComponent) { continue }
            let resolved = item.resolvingSymlinksInPath()
            // Un collegamento a un disco esterno: i dischi si guardano solo quando li scegli tu.
            if ExternalDisk.isExternal(resolved.path) { continue }
            let v = try? resolved.resourceValues(forKeys: fileKeySet)
            if v?.isDirectory == true {
                acc.excludedPaths.insert(resolved.path)
                let size = walk(resolved, acc: acc, label: item.lastPathComponent)
                folders.append(SizedItem(name: displayName(for: item), url: item, size: size))
            } else if v?.isRegularFile == true {
                looseFiles += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            }
        }
        if looseFiles > 0 {
            folders.append(SizedItem(name: "File sparsi nella Inizio", url: Safety.home, size: looseFiles))
        }
        // iCloud Drive (solo i file già scaricati sul Mac)
        if !isCancelled(), fm.fileExists(atPath: Safety.iCloudDrive.path) {
            let size = walk(Safety.iCloudDrive, acc: acc, label: "iCloud Drive")
            folders.append(SizedItem(name: "iCloud Drive (file scaricati)", url: Safety.iCloudDrive, size: size,
                                     note: "I file solo nel cloud non vengono aperti né scaricati."))
        }
        return folders.sorted { $0.size > $1.size }
    }

    private func displayName(for url: URL) -> String {
        fm.displayName(atPath: url.path)
    }

    /// Percorre una cartella sommando lo spazio occupato e raccogliendo
    /// file grandi, candidati doppioni e file di installazione.
    private func walk(_ root: URL, acc: Accumulator, label: String) -> Int64 {
        var total: Int64 = 0
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: fileKeys,
                                     options: [.skipsHiddenFiles],
                                     errorHandler: { url, error in
                                         acc.unreadable += 1
                                         if ExternalDisk.isExternal(url.path) { FolderReader.record(url, error) }
                                         return true
                                     }) else {
            acc.unreadable += 1
            return 0
        }
        for case let url as URL in en {
            if isCancelled() { break }
            let v = try? url.resourceValues(forKeys: fileKeySet)
            if v?.isSymbolicLink == true { continue }
            let isDir = v?.isDirectory == true

            if Safety.isProtected(url) {
                acc.protectedSkipped += 1
                if isDir { en.skipDescendants() }
                continue
            }
            if Safety.isCloudOnly(url, values: v) {
                acc.cloudOnly += 1
                if isDir { en.skipDescendants() }
                continue
            }
            if isDir {
                if acc.excludedPaths.contains(url.path) { en.skipDescendants(); continue }
                if v?.isPackage == true {
                    // App, librerie ecc.: contiamo lo spazio ma non guardiamo dentro.
                    total += directorySize(url)
                    en.skipDescendants()
                }
                continue
            }
            guard v?.isRegularFile == true else { continue }

            let allocated = Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            let logical = Int64(v?.fileSize ?? 0)
            total += allocated
            acc.files += 1

            let entry = FileEntry(url: url, size: logical, modified: v?.contentModificationDate)
            if logical >= Scanner.largeFileThreshold { acc.large.append(entry) }
            if logical >= dupMinSize { acc.candidates.append(entry) }
            if Scanner.installerExtensions.contains(url.pathExtension.lowercased()) { acc.installers.append(entry) }

            if acc.files % 200 == 0 {
                report("Analisi dei file: \(label)", "\(acc.files) file esaminati · \(url.lastPathComponent)")
            }
        }
        return total
    }

    /// Spazio occupato da una cartella (senza aprire file solo-cloud o protetti).
    func directorySize(_ root: URL) -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                     errorHandler: { _, _ in true }) else { return 0 }
        for case let url as URL in en {
            if isCancelled() { break }
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true {
                if Safety.isProtected(url) || Safety.isCloudOnly(url) { en.skipDescendants() }
                continue
            }
            if v?.isRegularFile == true {
                total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    // MARK: - Doppioni (confronto del contenuto, non del nome)

    private func findDuplicates(_ candidates: [FileEntry]) -> [DuplicateGroup] {
        // Solo dentro lo stesso disco: una copia sul Mac e una sul disco esterno sono un backup, non un doppione.
        struct Key: Hashable { let size: Int64; let disk: String? }
        let bySize = Dictionary(grouping: candidates, by: { Key(size: $0.size, disk: ExternalDisk.volume(of: $0.url.path)) }).filter { $0.value.count > 1 }
        let toCheck = bySize.values.reduce(0) { $0 + $1.count }
        var checked = 0
        var groups: [DuplicateGroup] = []

        for (key, files) in bySize {
            let size = key.size
            if isCancelled() { break }
            // Escludi collegamenti allo stesso file fisico (hard link).
            var seen = Set<String>()
            var unique: [FileEntry] = []
            for f in files {
                var st = stat()
                guard lstat(f.url.path, &st) == 0 else { continue }
                if seen.insert("\(st.st_dev)-\(st.st_ino)").inserted { unique.append(f) }
            }
            guard unique.count > 1 else { checked += files.count; continue }

            // Passo 1: impronta dei primi 64 KB. Passo 2: impronta completa.
            var byPartial: [String: [FileEntry]] = [:]
            for f in unique {
                checked += 1
                report("Ricerca doppioni", "Confronto \(checked) di \(toCheck) · \(f.name)")
                if let h = fingerprint(f.url, limit: 64 * 1_024) { byPartial[h, default: []].append(f) }
            }
            for (_, partial) in byPartial where partial.count > 1 {
                var byFull: [String: [FileEntry]] = [:]
                for f in partial {
                    if isCancelled() { break }
                    report("Ricerca doppioni", "Verifica completa · \(f.name)")
                    if let h = fingerprint(f.url, limit: nil) { byFull[h, default: []].append(f) }
                }
                for (_, same) in byFull where same.count > 1 {
                    groups.append(DuplicateGroup(size: size, files: same.sorted { $0.url.path < $1.url.path }))
                }
            }
        }
        return groups.sorted { $0.reclaimable > $1.reclaimable }
    }

    /// Impronta SHA-256 del contenuto (lettura soltanto).
    private func fingerprint(_ url: URL, limit: Int?) -> String? {
        if Safety.isCloudOnly(url) { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var readTotal = 0
        let chunk = 1 << 20
        while true {
            if isCancelled() { return nil }
            let want = limit.map { min(chunk, $0 - readTotal) } ?? chunk
            if want <= 0 { break }
            let data: Data? = autoreleasepool { try? handle.read(upToCount: want) }
            guard let data, !data.isEmpty else { break }
            hasher.update(data: data)
            readTotal += data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - App

    private func appBundles(in dir: URL, depth: Int) -> [URL] {
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                       options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for item in items {
            if item.pathExtension == "app" {
                result.append(item)
            } else if depth > 0, (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                result += appBundles(in: item, depth: depth - 1)
            }
        }
        return result
    }

    private func scanApps() -> ([AppEntry], Set<String>) {
        report("App installate", "Elenco le app…", force: true)
        let dirs = [URL(fileURLWithPath: "/Applications"), Safety.home.appendingPathComponent("Applications")]
        let bundles = dirs.flatMap { appBundles(in: $0, depth: 1) }
        var apps: [AppEntry] = []
        for (i, url) in bundles.enumerated() {
            if isCancelled() { break }
            let info = Bundle(url: url)?.infoDictionary ?? [:]
            let bid = (info["CFBundleIdentifier"] as? String) ?? ""
            let name = url.deletingPathExtension().lastPathComponent
            report("App installate", "\(i + 1) di \(bundles.count) · \(name)")
            let version = (info["CFBundleShortVersionString"] as? String) ?? ""
            let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt").path
            apps.append(AppEntry(url: url, name: name, bundleID: bid, version: version,
                                 size: directorySize(url), lastUsed: Meta.lastUsed(url),
                                 isApple: bid.hasPrefix("com.apple."),
                                 fromAppStore: fm.fileExists(atPath: receipt)))
        }
        // File collegati a ogni app (come fa AppCleaner), con regole strette.
        attachRelatedFiles(to: &apps)

        // App di sistema: servono solo per non scambiare i loro dati per "residui".
        var systemIDs = Set<String>()
        for dir in ["/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices"] {
            for url in appBundles(in: URL(fileURLWithPath: dir), depth: 0) {
                if let id = Bundle(url: url)?.bundleIdentifier { systemIDs.insert(id.lowercased()) }
            }
        }
        return (apps.sorted { $0.sortLastUsed < $1.sortLastUsed }, systemIDs)
    }

    /// Cerca nella Libreria i file che portano ESATTAMENTE l'identificativo
    /// dell'app (es. com.spotify.client) o il suo nome esatto.
    private func attachRelatedFiles(to apps: inout [AppEntry]) {
        let lib = Safety.home.appendingPathComponent("Library")
        let folders = ["Application Support", "Caches", "Preferences", "Containers", "Saved Application State",
                       "HTTPStorages", "WebKit", "Logs", "LaunchAgents", "Application Scripts", "Cookies"]
        let nameMatchFolders: Set<String> = ["Application Support", "Caches", "Logs"]
        var listing: [(folder: String, url: URL, lower: String)] = []
        for folder in folders {
            let dir = lib.appendingPathComponent(folder)
            for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? [] {
                listing.append((folder, item, item.lastPathComponent.lowercased()))
            }
        }
        for i in apps.indices {
            if isCancelled() { return }
            let app = apps[i]
            let bid = app.bundleID.lowercased()
            guard !bid.isEmpty, !app.isApple, bid != "com.ignazio.puliziamac" else { continue }
            let name = app.name.lowercased()
            report("App installate", "File collegati a \(app.name)")
            var related: [SizedItem] = []
            for entry in listing {
                let n = entry.lower
                var match = n == bid || n == bid + ".plist" || n == bid + ".savedstate" || n == bid + ".binarycookies"
                if !match && (entry.folder == "Preferences" || entry.folder == "LaunchAgents") {
                    match = n.hasPrefix(bid + ".") && n.hasSuffix(".plist")
                }
                if !match && nameMatchFolders.contains(entry.folder) && name.count >= 4 {
                    match = n == name
                }
                if match {
                    related.append(SizedItem(name: "\(entry.folder)/\(entry.url.lastPathComponent)", url: entry.url,
                                             size: itemSize(entry.url), note: "Dati di \(app.name)"))
                }
            }
            apps[i].related = related.sorted { $0.size > $1.size }
        }
    }

    func itemSize(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        if v?.isDirectory == true { return directorySize(url) }
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
    }

    // MARK: - Libreria: cache, log, cestino, backup, residui

    private func scanLibrary(into result: inout ScanReport, apps: [AppEntry], systemBundleIDs: Set<String>) {
        let lib = Safety.home.appendingPathComponent("Library")
        let matcher = LeftoverMatcher(apps: apps, systemBundleIDs: systemBundleIDs)

        // Cache
        report("Cache e residui", "Misuro le cache…", force: true)
        let cachesDir = lib.appendingPathComponent("Caches")
        var caches: [SizedItem] = []
        var leftovers: [SizedItem] = []
        for item in (try? fm.contentsOfDirectory(at: cachesDir, includingPropertiesForKeys: nil, options: [])) ?? [] {
            if isCancelled() { return }
            report("Cache e residui", item.lastPathComponent)
            let size = directorySize(item)
            guard size > 0 else { continue }
            let orphan = !matcher.belongsToKnownApp(item.lastPathComponent)
            caches.append(SizedItem(name: item.lastPathComponent, url: item, size: size,
                                    note: orphan ? "App forse non più installata" : nil))
        }
        result.caches = caches.sorted { $0.size > $1.size }

        // Log
        result.logsSize = directorySize(lib.appendingPathComponent("Logs"))

        // Cestino (leggibile solo con Accesso completo al disco)
        let trash = Safety.home.appendingPathComponent(".Trash")
        if (try? fm.contentsOfDirectory(atPath: trash.path)) != nil {
            result.trashSize = directorySize(trash)
        }

        // Backup di iPhone/iPad
        let backups = lib.appendingPathComponent("Application Support/MobileSync/Backup")
        if fm.fileExists(atPath: backups.path) {
            if let items = try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                result.deviceBackups = items.map { b in
                    let date = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    let device = deviceName(in: b) ?? b.lastPathComponent
                    return SizedItem(name: device, url: b, size: directorySize(b), note: "Ultimo backup: \(Fmt.date(date))")
                }.sorted { $0.size > $1.size }
            } else {
                result.deviceBackupsReadable = false
            }
        }

        // Possibili residui in Application Support
        report("Cache e residui", "Cerco residui di app disinstallate…", force: true)
        let support = lib.appendingPathComponent("Application Support")
        for item in (try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [] {
            if isCancelled() { return }
            if matcher.belongsToKnownApp(item.lastPathComponent) { continue }
            let size = directorySize(item)
            if size >= Scanner.leftoverMinSize {
                leftovers.append(SizedItem(name: item.lastPathComponent, url: item, size: size,
                                           note: "Dati di un'app che sembra non più installata"))
            }
        }
        for cache in result.caches where cache.note != nil && cache.size >= Scanner.leftoverMinSize {
            leftovers.append(SizedItem(name: cache.name, url: cache.url, size: cache.size,
                                       note: "Cache di un'app che sembra non più installata"))
        }
        result.leftovers = leftovers.sorted { $0.size > $1.size }
    }

    private func deviceName(in backup: URL) -> String? {
        let plist = backup.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return dict["Device Name"] as? String
    }
}

/// Decide (in modo prudente) se una cartella appartiene a un'app installata
/// o a macOS. Nel dubbio dice "appartiene", così non viene segnalata.
struct LeftoverMatcher {
    let appNames: [String]
    let bundleIDs: [String]
    let vendors: Set<String>

    static let appleFolders: Set<String> = [
        "addressbook", "animoji", "callhistorydb", "callhistorytransactions", "clouddocs", "crashreporter",
        "diskimages", "dock", "facetime", "fileprovider", "knowledge", "mobilesync", "syncservices", "icloud",
        "icdd", "accounts", "appstore", "configurationprofiles", "differentialprivacy", "fontregistry",
        "homeenergyd", "identityservicesd", "quicklook", "siritts", "siri", "trustedpeershelper", "ubiquity",
        "videosubscriptionsd", "networkserviceproxy", "cloudkit", "applemediaservices", "callservices",
        "safari", "spotlight", "contactsd", "coreparsec", "rapportd", "icloudmailagent", "locationaccessstored",
        "mail", "messages", "photos", "shortcuts", "wallet", "metal", "geoservices", "familycircle",
        "homekit", "maps", "news", "stocks", "weather", "podcasts", "music", "tv", "books", "notes",
        "reminders", "calendar", "calendars", "contacts", "keychain", "assistant", "assistants", "voicetrigger",
        "audiocomponentcache", "cache", "caches", "logs", "crashes", "diagnostics", "persistentdata",
        "storeassets", "storekit", "screentimeagent", "biome", "duetexpertcenter", "personalizationportrait",
        "passkit", "game center", "gamecenter", "itunes", "xcode", "developer", "systemmigration",
        "sharedfilelist", "fseventsd", "mds", "cloudd", "bird", "nsurlsessiond", "homed", "callkit",
        "familysharing", "appintents", "intents", "translation", "remindd", "sirikit", "textinput",
        "vmware", "javaappletplugin", "audio", "midi", "speech", "mobilemeaccounts", "osanalytics"
    ]

    init(apps: [AppEntry], systemBundleIDs: Set<String>) {
        appNames = apps.map { LeftoverMatcher.norm($0.name) }.filter { $0.count >= 3 }
        let ids = apps.map { $0.bundleID.lowercased() } + Array(systemBundleIDs)
        bundleIDs = ids.filter { !$0.isEmpty }
        var v = Set<String>()
        for id in bundleIDs {
            let parts = id.split(separator: ".")
            if parts.count >= 2 { v.insert(LeftoverMatcher.norm(String(parts[1]))) }
        }
        v.remove("apple")
        vendors = v
    }

    static func norm(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    func belongsToKnownApp(_ folderName: String) -> Bool {
        let lower = folderName.lowercased()
        if lower.hasPrefix("com.apple") || lower.hasPrefix("apple") || lower.contains("apple") { return true }
        let n = LeftoverMatcher.norm(folderName)
        if n.count < 3 { return true }
        if LeftoverMatcher.appleFolders.contains(n) || LeftoverMatcher.appleFolders.contains(lower) { return true }
        if vendors.contains(n) { return true }
        for id in bundleIDs {
            if id == lower || id.hasPrefix(lower + ".") || lower.hasPrefix(id) { return true }
            let parts = id.split(separator: ".")
            if parts.count >= 2, lower.hasPrefix(parts.prefix(2).joined(separator: ".")) { return true }
        }
        for app in appNames {
            if app.contains(n) || n.contains(app) { return true }
        }
        return false
    }
}
