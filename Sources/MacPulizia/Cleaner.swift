import Foundation
import AppKit
import Darwin

enum CleanupCategory: String, Codable, CaseIterable {
    case duplicate = "Doppioni"
    case largeFile = "File grandi"
    case installer = "File di installazione"
    case cache = "Cache"
    case leftover = "Residui di app"
    case app = "App"
    case appData = "Dati delle app"
    case similar = "File simili"
    case compressed = "Compressione"
    case converted = "Conversione"
    case extracted = "Zip aperti"
}

struct CleanupItem: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let size: Int64
    let category: CleanupCategory
    let reason: String

    /// Nome del disco esterno su cui sta il file (nil = è sul Mac).
    var diskName: String? { ExternalDisk.name(for: url.path) }
    var isInICloud: Bool { url.path.hasPrefix(Safety.iCloudDrive.path + "/") }
}

/// Una riga del registro: dove stava il file e dove è finito nel Cestino.
struct LogEntry: Codable, Identifiable {
    var id = UUID()
    let operationID: UUID
    let date: Date
    var originalPath: String
    var trashPath: String
    let size: Int64
    let category: String
    var restored = false
    /// Solo per le compressioni: dove sta la versione compressa e quanto pesa.
    /// Ripristinando, la versione compressa va nel Cestino e torna l'originale.
    var replacementPath: String? = nil
    var newSize: Int64? = nil
    /// Solo per i dischi esterni: quale disco era (due dischi possono avere lo stesso nome).
    var diskID: String? = nil

    init(operationID: UUID, date: Date, originalPath: String, trashPath: String, size: Int64, category: String,
         restored: Bool = false, replacementPath: String? = nil, newSize: Int64? = nil) {
        self.operationID = operationID
        self.date = date
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.size = size
        self.category = category
        self.restored = restored
        self.replacementPath = replacementPath
        self.newSize = newSize
        diskID = ExternalDisk.identifier(for: originalPath)
    }

    var name: String { (originalPath as NSString).lastPathComponent }
}

struct FailedItem: Identifiable {
    let id = UUID()
    let item: CleanupItem
    let reason: String
}

struct CleanupResult {
    var moved: [LogEntry] = []
    var failed: [FailedItem] = []
    var movedSize: Int64 { moved.reduce(0) { $0 + $1.size } }
}

/// L'unico punto dell'app che sposta file. Sposta SOLO nel Cestino
/// (mai eliminazione definitiva) e solo dopo una serie di controlli.
enum Cleaner {
    private static let fm = FileManager.default

    /// Sottocartelle della Libreria in cui si può spostare un elemento
    /// (solo elementi DIRETTAMENTE dentro di esse).
    static let allowedLibraryFolders: Set<String> = [
        "Caches", "Application Support", "Preferences", "Containers", "Saved Application State",
        "HTTPStorages", "WebKit", "Logs", "LaunchAgents", "Application Scripts", "Cookies"
    ]

    static var forbiddenPaths: Set<String> {
        let home = Safety.home.path
        var set: Set<String> = [home, "/Applications", home + "/Library", home + "/Applications",
                                Safety.iCloudDrive.path, home + "/Library/Mobile Documents"]
        for name in ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public"] {
            set.insert(home + "/" + name)
            set.insert(Safety.iCloudDrive.path + "/" + name)
        }
        for folder in allowedLibraryFolders { set.insert(home + "/Library/" + folder) }
        return set
    }

    /// Restituisce il motivo per cui un elemento NON va toccato, oppure nil se è consentito.
    static func refusalReason(for url: URL) -> String? {
        let std = url.standardizedFileURL
        let path = std.path
        let home = Safety.home.path
        let inHome = path.hasPrefix(home + "/")
        let inApps = path.hasPrefix("/Applications/")

        let onDisk = ExternalDisk.isExternal(path)

        guard inHome || inApps || onDisk else { return "Fuori dalle cartelle consentite" }
        if let why = ExternalDisk.refusal(std) { return why }
        if ExternalDisk.isVolumeRoot(std) { return "È un disco intero: non si tocca" }
        if forbiddenPaths.contains(path) { return "È una cartella principale del Mac: non si tocca" }
        if Safety.isProtected(std) { return "Elemento protetto (sistema, Foto o Portachiavi)" }

        let lib = home + "/Library/"
        if path.hasPrefix(lib) && !path.hasPrefix(Safety.iCloudDrive.path + "/") {
            let parts = path.dropFirst(lib.count).split(separator: "/")
            guard parts.count == 2, allowedLibraryFolders.contains(String(parts[0])) else {
                return "Parte della Libreria che l'app non tocca"
            }
            let lower = String(parts[1]).lowercased()
            if lower.hasPrefix("com.apple") { return "Dati di macOS: non si toccano" }
            if let running = runningAppUsing(folderName: lower) {
                return "\(running) è aperta: chiudila e riprova"
            }
        }

        if path.hasSuffix(".app") {
            let bid = Bundle(url: std)?.bundleIdentifier ?? ""
            if bid.hasPrefix("com.apple.") { return "App Apple: non si rimuove da qui" }
            if bid == "com.ignazio.puliziamac" { return "È questa app" }
            if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.standardizedFileURL.path == path }) {
                return "L'app è aperta: chiudila e riprova"
            }
        } else if inApps {
            return "In Applicazioni si possono spostare solo app intere"
        }

        var st = stat()
        if lstat(path, &st) != 0 { return "Non esiste più" }
        return nil
    }

    private static func runningAppUsing(folderName: String) -> String? {
        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier?.lowercased() else { continue }
            if folderName == bid || folderName.hasPrefix(bid + ".") {
                return app.localizedName ?? bid
            }
        }
        return nil
    }

    /// Sposta gli elementi nel Cestino, uno per uno, annotando tutto.
    static func run(_ items: [CleanupItem], operationID: UUID,
                    progress: (Int, String) -> Void) -> CleanupResult {
        var result = CleanupResult()
        let date = Date()
        for (i, item) in items.enumerated() {
            progress(i, item.url.lastPathComponent)
            if let reason = refusalReason(for: item.url) {
                result.failed.append(FailedItem(item: item, reason: reason))
                continue
            }
            do {
                var resulting: NSURL?
                try fm.trashItem(at: item.url, resultingItemURL: &resulting)
                result.moved.append(LogEntry(operationID: operationID, date: date,
                                             originalPath: item.url.path,
                                             trashPath: (resulting as URL?)?.path ?? "",
                                             size: item.size, category: item.category.rawValue))
            } catch {
                result.failed.append(FailedItem(item: item, reason: "macOS non ha permesso lo spostamento: \(error.localizedDescription)"))
            }
        }
        return result
    }

    /// Rimette un elemento dal Cestino al suo posto. nil = riuscito.
    static func restore(_ entry: LogEntry) -> String? {
        let src = URL(fileURLWithPath: entry.trashPath)
        let dst = URL(fileURLWithPath: entry.originalPath)
        if let volume = ExternalDisk.volume(of: entry.originalPath) {
            if let why = ExternalDisk.problem(volume: volume) { return why }
            if let was = entry.diskID, let now = ExternalDisk.identifier(for: entry.originalPath), was != now {
                return "Il disco collegato si chiama «\(ExternalDisk.name(ofVolume: volume))» ma non è quello di prima: collega quello giusto e riprova."
            }
        }
        guard !entry.trashPath.isEmpty, fm.fileExists(atPath: src.path) else {
            return "Non si trova più dove era stato messo (forse il Cestino è stato svuotato o il file è stato spostato)."
        }
        // Compressione: prima la versione compressa va nel Cestino, così l'originale può tornare al suo posto.
        if let rep = entry.replacementPath, fm.fileExists(atPath: rep) {
            do {
                try fm.trashItem(at: URL(fileURLWithPath: rep), resultingItemURL: nil)
            } catch {
                return "Non riesco a mettere nel Cestino la versione compressa: \(error.localizedDescription)"
            }
        }
        // Cartella rinominata cambiando solo maiuscole/minuscole: per il Mac è lo stesso nome, si passa da un nome temporaneo.
        if src.path != dst.path && src.path.lowercased() == dst.path.lowercased() {
            let tmp = src.deletingLastPathComponent().appendingPathComponent(".neatnik-\(UUID().uuidString)")
            do {
                try fm.moveItem(at: src, to: tmp)
                do { try fm.moveItem(at: tmp, to: dst) } catch { try? fm.moveItem(at: tmp, to: src); throw error }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if fm.fileExists(atPath: dst.path) {
            return "Nella posizione originale c'è già un elemento con lo stesso nome."
        }
        do {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: src, to: dst)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// Registro permanente delle pulizie, per poter ripristinare.
enum CleanupLog {
    static var fileURL: URL {
        Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac/registro-pulizie.json")
    }

    static func load() -> [LogEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([LogEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [LogEntry]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        guard let data = try? enc.encode(entries) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

enum TimeMachine {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!

    /// Data dell'ultimo backup Time Machine (sola lettura, tramite tmutil). nil = non trovato.
    static func latestBackupDate() -> Date? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        p.arguments = ["latestbackup"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let range = text.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: String(text[range]))
    }
}

// MARK: Spazio recuperato (1.10)

/// Quanto spazio Neatnik ha liberato finora, contato dal registro (Cronologia).
/// - pulizie (Doppioni, File grandi, Cache, App…): tutto il file;
/// - Comprimi e Converti: la differenza fra l'originale e la versione nuova;
/// - riordini, nomi nuovi, zip aperti e app all'avvio non liberano spazio e non si contano.
/// Ciò che hai ripristinato non si conta. Il Cestino si svuota da solo dopo 30 giorni (o lo svuoti tu).
enum SpaceSaved {
    static let notSaving: Set<String> = ["Riordino", "Rinomina", "Rinomina cartella", "Avvio",
                                         CleanupCategory.extracted.rawValue]

    static func bytes(in entry: LogEntry) -> Int64 {
        guard !entry.restored, !notSaving.contains(entry.category) else { return 0 }
        if let n = entry.newSize { return max(0, entry.size - n) }
        return max(0, entry.size)
    }

    static func total(_ log: [LogEntry]) -> Int64 { log.reduce(0) { $0 + bytes(in: $1) } }

    /// Da quando si conta (la prima voce del registro).
    static func since(_ log: [LogEntry]) -> Date? { log.map(\.date).min() }
}
