import Foundation

struct FileEntry: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let size: Int64
    let modified: Date?
    var lastUsed: Date? = nil

    var name: String { url.lastPathComponent }
    var folder: String { Fmt.shortPath(url.deletingLastPathComponent()) }
    var lastActivity: Date? { lastUsed ?? modified }
    var sortActivity: Date { lastActivity ?? .distantPast }
}

struct DuplicateGroup: Identifiable {
    let id = UUID()
    let size: Int64
    let files: [FileEntry]

    /// Spazio recuperabile tenendo una sola copia.
    var reclaimable: Int64 { size * Int64(max(files.count - 1, 0)) }

    /// Suggerimento: tenere la copia più vecchia (probabile originale).
    var suggestedKeep: URL? {
        files.min { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }?.url
    }
}

struct SizedItem: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
    let size: Int64
    var note: String? = nil
}

struct AppEntry: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let size: Int64
    let lastUsed: Date?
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

struct ScanReport {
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
