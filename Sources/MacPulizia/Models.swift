import Foundation

struct FileEntry: Identifiable, Hashable, Codable {
    private(set) var id = UUID()
    let url: URL
    let size: Int64
    let modified: Date?
    var lastUsed: Date? = nil

    var name: String { url.lastPathComponent }
    var folder: String { Fmt.shortPath(url.deletingLastPathComponent()) }
    var lastActivity: Date? { lastUsed ?? modified }
    var sortActivity: Date { lastActivity ?? .distantPast }
}

struct DuplicateGroup: Identifiable, Codable {
    private(set) var id = UUID()
    let size: Int64
    let files: [FileEntry]

    /// Spazio recuperabile tenendo una sola copia.
    var reclaimable: Int64 { size * Int64(max(files.count - 1, 0)) }

    /// Suggerimento (1.10.6): tenere la copia già sistemata, cioè quella nelle cartelle ordinate
    /// (es. «Documenti/7. PERSONALE/…») e con il nome nel formato «[Ente] …». Le copie in Download, Scrivania,
    /// INBOX, «Da eliminare», «Da smistare» o con nomi tipo «copia», « (1)» sono quelle da cestinare.
    /// A parità di punteggio vince la più vecchia (il probabile originale), poi il percorso più corto.
    /// Prima vinceva sempre la più vecchia, che spesso era proprio quella non ancora sistemata.
    var suggestedKeep: URL? {
        files.min { a, b in
            let sa = Self.placementScore(a.url), sb = Self.placementScore(b.url)
            if sa != sb { return sa > sb }
            let ma = a.modified ?? .distantFuture, mb = b.modified ?? .distantFuture
            if ma != mb { return ma < mb }
            return a.url.path.count < b.url.path.count
        }?.url
    }

    /// Quanto una copia sembra «già sistemata»: più alto = da tenere.
    static func placementScore(_ url: URL) -> Int {
        let home = Safety.home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let base = ExternalDisk.volume(of: path) ?? home
        let rel = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
        let comps = rel.components(separatedBy: "/")
        let folders = comps.dropLast().map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let name = url.deletingPathExtension().lastPathComponent
        var score = 0
        // Dove sta.
        if let top = folders.first, ["downloads", "desktop"].contains(top) { score -= 30 }
        if folders.contains(where: { f in ["inbox", "da eliminare", "da smistare", "da spostare", "da sistemare", "vari da smistare"].contains { f.hasPrefix($0) } }) {
            score -= 30
        }
        if folders.contains(where: { $0.range(of: #"^\d{1,2}\. "#, options: .regularExpression) != nil }) { score += 20 }
        if let top = folders.first, top == "documents" { score += 5 }
        // Come si chiama.
        if name.hasPrefix("[") && name.contains("]") { score += 10 }
        if name.range(of: #"^\[[^\]]+\] (19|20)\d{2}-\d{2}( |$)"#, options: .regularExpression) != nil
            || name.range(of: #"^(19|20)\d{2}-\d{2} "#, options: .regularExpression) != nil { score += 5 }
        if name.range(of: #"(?i)(^copia di |^copy of | copia( \d+)?$| copy( \d+)?$| \(\d{1,3}\)$)"#, options: .regularExpression) != nil { score -= 10 }
        return score
    }
}

struct SizedItem: Identifiable, Codable {
    private(set) var id = UUID()
    let name: String
    let url: URL
    var size: Int64
    var note: String? = nil
}

struct AppEntry: Identifiable, Codable {
    private(set) var id = UUID()
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let size: Int64
    var lastUsed: Date?
    let isApple: Bool
    let fromAppStore: Bool
    /// File di supporto dell'app trovati nella Libreria (preferenze, cache, dati).
    var related: [SizedItem] = []

    var relatedSize: Int64 { related.reduce(0) { $0 + $1.size } }
    var totalSize: Int64 { size + relatedSize }

    var sortLastUsed: Date { lastUsed ?? .distantPast }
    var kind: String { isApple ? "Apple" : (fromAppStore ? "App Store" : "Scaricata dal web") }

    func unused(days: Int) -> Bool {
        guard let d = lastUsed else { return true }
        return d < Date().addingTimeInterval(-Double(days) * 86_400)
    }
}

struct ScanReport: Codable {
    var date = Date()
    var duration: TimeInterval = 0
    var homeFolders: [SizedItem] = []
    var largeFiles: [FileEntry] = []
    var duplicates: [DuplicateGroup] = []
    var caches: [SizedItem] = []
    var logsSize: Int64 = 0
    var trashSize: Int64? = nil
    var installers: [FileEntry] = []
    var deviceBackups: [SizedItem] = []
    var deviceBackupsReadable = true
    var leftovers: [SizedItem] = []
    var apps: [AppEntry] = []
    var filesExamined = 0
    var cloudOnlySkipped = 0
    var protectedSkipped = 0
    var unreadable = 0

    static let oneYearAgo = Date().addingTimeInterval(-365 * 86_400)

    var duplicatesReclaimable: Int64 { duplicates.reduce(0) { $0 + $1.reclaimable } }
    var cachesTotal: Int64 { caches.reduce(0) { $0 + $1.size } + logsSize }
    var installersTotal: Int64 { installers.reduce(0) { $0 + $1.size } }
    var leftoversTotal: Int64 { leftovers.reduce(0) { $0 + $1.size } }
    var oldLargeFiles: [FileEntry] { largeFiles.filter { $0.sortActivity < ScanReport.oneYearAgo } }
    var oldLargeTotal: Int64 { oldLargeFiles.reduce(0) { $0 + $1.size } }
    var unusedApps: [AppEntry] { apps.filter { !$0.isApple && $0.unused(days: 180) } }
    var unusedAppsTotal: Int64 { unusedApps.reduce(0) { $0 + $1.totalSize } }

    /// Toglie dal resoconto gli elementi già spostati nel Cestino.
    mutating func remove(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        // Vanno nel Cestino: lo spazio si sposta dalle cartelle al Cestino (1.13), per la Panoramica.
        var sizes: [URL: Int64] = [:]
        for f in largeFiles + installers + duplicates.flatMap(\.files) where urls.contains(f.url) { sizes[f.url] = f.size }
        for (u, size) in sizes {
            if let i = homeFolders.indices.filter({ u.path.hasPrefix(homeFolders[$0].url.path + "/") })
                .max(by: { homeFolders[$0].url.path.count < homeFolders[$1].url.path.count }) {
                homeFolders[i].size = max(0, homeFolders[i].size - size)
            }
        }
        for s in caches + leftovers + apps.flatMap(\.related) where urls.contains(s.url) { sizes[s.url] = s.size }
        for a in apps where urls.contains(a.url) { sizes[a.url] = a.size }
        if let t = trashSize { trashSize = t + sizes.values.reduce(0, +) }
        largeFiles.removeAll { urls.contains($0.url) }
        installers.removeAll { urls.contains($0.url) }
        caches.removeAll { urls.contains($0.url) }
        leftovers.removeAll { urls.contains($0.url) }
        apps.removeAll { urls.contains($0.url) }
        for i in apps.indices { apps[i].related.removeAll { urls.contains($0.url) } }
        duplicates = duplicates.compactMap { g in
            let left = g.files.filter { !urls.contains($0.url) }
            return left.count > 1 ? DuplicateGroup(size: g.size, files: left) : nil
        }
    }
}
