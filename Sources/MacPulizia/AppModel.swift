import Foundation
import SwiftUI
import AppKit

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
    func reset() { lock.lock(); value = false; lock.unlock() }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var report: ScanReport? { didSet { rebuildCandidates() } }
    @Published var isScanning = false
    @Published var phase = ""
    @Published var detail = ""
    @Published var fullDiskAccess = Safety.hasFullDiskAccess()
    @Published var disk = DiskInfo.current()
    @Published var wasCancelled = false

    // Selezione e pulizia
    @Published var selected: Set<URL> = []
    @Published var showReview = false
    @Published var isCleaning = false
    @Published var cleaningProgress = ""
    @Published var lastResult: CleanupResult?
    @Published var log: [LogEntry] = CleanupLog.load()
    @Published var lastBackup: Date?
    @Published var backupChecked = false

    let organizer = OrganizerModel()
    let compressor = CompressModel()
    let renamer = RenameModel()
    let merger = MergeModel()
    let converter = ConvertModel()

    private(set) var candidates: [URL: CleanupItem] = [:]
    private let flag = CancelFlag()

    // MARK: Analisi

    func startScan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        wasCancelled = false
        phase = "Avvio…"
        detail = ""
        flag.reset()
        fullDiskAccess = Safety.hasFullDiskAccess()
        let flag = self.flag

        Task.detached(priority: .userInitiated) { [weak self] in
            let scanner = Scanner(isCancelled: { flag.isCancelled }, progress: { phase, detail in
                Task { @MainActor [weak self] in
                    self?.phase = phase
                    self?.detail = detail
                }
            })
            let result = scanner.run()
            let cancelled = flag.isCancelled
            await MainActor.run { [weak self] in
                guard let self else { return }
                if cancelled {
                    self.wasCancelled = true
                } else {
                    self.report = result
                    self.selected = []
                }
                self.isScanning = false
                self.disk = DiskInfo.current()
            }
        }
    }

    func cancelScan() { flag.cancel() }

    func refreshPermissions() { fullDiskAccess = Safety.hasFullDiskAccess() }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Elementi selezionabili

    private func rebuildCandidates() {
        var c: [URL: CleanupItem] = [:]
        guard let r = report else { candidates = [:]; selected = []; return }
        for g in r.duplicates {
            let keepName = g.files.first { $0.url == g.suggestedKeep }?.name ?? "l'originale"
            for f in g.files {
                c[f.url] = CleanupItem(url: f.url, size: f.size, category: .duplicate,
                                       reason: "Copia identica di «\(keepName)» (\(g.files.count) copie in tutto)")
            }
        }
        for f in r.largeFiles {
            c[f.url] = CleanupItem(url: f.url, size: f.size, category: .largeFile,
                                   reason: "Ultimo uso: \(Fmt.ago(f.lastActivity))")
        }
        for f in r.installers {
            c[f.url] = CleanupItem(url: f.url, size: f.size, category: .installer,
                                   reason: "File di installazione: di solito non serve più dopo aver installato l'app")
        }
        for item in r.caches where !item.name.lowercased().hasPrefix("com.apple") {
            c[item.url] = CleanupItem(url: item.url, size: item.size, category: .cache,
                                      reason: "Dati temporanei: l'app li ricrea se servono")
        }
        for item in r.leftovers {
            c[item.url] = CleanupItem(url: item.url, size: item.size, category: .leftover,
                                      reason: "Nessuna app installata ha un nome simile a «\(item.name)». Controlla che non sia di un'app che usi ancora.")
        }
        for app in r.apps where !app.isApple {
            c[app.url] = CleanupItem(url: app.url, size: app.size, category: .app,
                                     reason: "Ultima apertura: \(Fmt.ago(app.lastUsed))")
            for rel in app.related {
                c[rel.url] = CleanupItem(url: rel.url, size: rel.size, category: .appData,
                                         reason: "File di supporto di \(app.name)")
            }
        }
        candidates = c
        selected = selected.filter { c[$0] != nil }
    }

    func isSelectable(_ url: URL) -> Bool { candidates[url] != nil }

    func binding(for url: URL) -> Binding<Bool> {
        Binding(get: { self.selected.contains(url) },
                set: { self.setSelected(url, $0) })
    }

    func setSelected(_ url: URL, _ on: Bool) {
        guard candidates[url] != nil else { return }
        if on { selected.insert(url) } else { selected.remove(url) }
        // Selezionando un'app si selezionano anche i suoi file di supporto.
        if candidates[url]?.category == .app, let app = report?.apps.first(where: { $0.url == url }) {
            for rel in app.related {
                if on { selected.insert(rel.url) } else { selected.remove(rel.url) }
            }
        }
    }

    /// In un gruppo di doppioni deve restare sempre almeno una copia non selezionata.
    func canSelect(_ url: URL, in group: DuplicateGroup) -> Bool {
        if selected.contains(url) { return true }
        return group.files.filter { !selected.contains($0.url) }.count > 1
    }

    func selectCopies(of group: DuplicateGroup) {
        guard let keep = group.suggestedKeep else { return }
        for f in group.files where f.url != keep { selected.insert(f.url) }
        selected.remove(keep)
    }

    func selectAllCopies() {
        report?.duplicates.forEach { selectCopies(of: $0) }
    }

    func select(_ urls: [URL]) {
        for u in urls where candidates[u] != nil { selected.insert(u) }
    }

    func deselect(_ urls: [URL]) {
        for u in urls { selected.remove(u) }
    }

    var selectedItems: [CleanupItem] {
        let order = CleanupCategory.allCases
        return selected.compactMap { candidates[$0] }.sorted {
            let a = order.firstIndex(of: $0.category)!, b = order.firstIndex(of: $1.category)!
            return a != b ? a < b : $0.size > $1.size
        }
    }

    var selectedSize: Int64 { selected.compactMap { candidates[$0]?.size }.reduce(0, +) }

    /// Gruppi di doppioni in cui sarebbero selezionate tutte le copie (non permesso).
    var duplicateViolations: [DuplicateGroup] {
        (report?.duplicates ?? []).filter { g in g.files.allSatisfy { selected.contains($0.url) } }
    }

    // MARK: Pulizia

    func openReview() {
        lastResult = nil
        showReview = true
        backupChecked = false
        Task.detached {
            let date = TimeMachine.latestBackupDate()
            await MainActor.run { [weak self] in
                self?.lastBackup = date
                self?.backupChecked = true
            }
        }
    }

    /// Controlla l'ultimo backup di Time Machine (per la pagina Salute del Mac).
    func checkBackup() {
        Task.detached {
            let date = TimeMachine.latestBackupDate()
            await MainActor.run { [weak self] in
                self?.lastBackup = date
                self?.backupChecked = true
            }
        }
    }

    func startCleanup() {
        guard !isCleaning, duplicateViolations.isEmpty else { return }
        let items = selectedItems
        guard !items.isEmpty else { return }
        isCleaning = true
        let opID = UUID()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Cleaner.run(items, operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    self?.cleaningProgress = "\(i + 1) di \(items.count) · \(name)"
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.log.append(contentsOf: result.moved)
                CleanupLog.save(self.log)
                let movedPaths = Set(result.moved.map { $0.originalPath })
                let movedURLs = Set(items.filter { movedPaths.contains($0.url.path) }.map { $0.url })
                self.report?.remove(movedURLs)
                self.selected.subtract(movedURLs)
                self.lastResult = result
                self.isCleaning = false
                self.disk = DiskInfo.current()
            }
        }
    }

    // MARK: Ripristino

    @discardableResult
    func restore(_ entryID: UUID) -> String? {
        guard let i = log.firstIndex(where: { $0.id == entryID }), !log[i].restored else { return nil }
        if let error = Cleaner.restore(log[i]) { return "\(log[i].name): \(error)" }
        log[i].restored = true
        CleanupLog.save(log)
        return nil
    }

    func restoreOperation(_ opID: UUID) -> [String] {
        log.filter { $0.operationID == opID && !$0.restored }.compactMap { restore($0.id) }
    }
}
