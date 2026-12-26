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
    @Published var report: ScanReport? {
        didSet {
            rebuildCandidates()
            if let report { DashStore.save(report) }
        }
    }
    @Published var isScanning = false
    @Published var phase = ""
    @Published var detail = ""
    @Published var fullDiskAccess = Safety.hasFullDiskAccess()
    @Published var disk = DiskInfo.current()
    @Published var wasCancelled = false

    // Panoramica (2.0)
    @Published var spaceHistory: [SpacePoint] = []
    /// Sta rileggendo l'ultima analisi salvata.
    @Published var loadingSaved = false
    var savedOpened = false
    /// «Rivedi i file fermi da un anno» dalla Panoramica: File grandi si apre già filtrato.
    var openOnlyOldLarge = false

    // Selezione e pulizia
    @Published var selected: Set<URL> = []
    @Published var showReview = false
    @Published var isCleaning = false
    @Published var cleaningProgress = ""
    @Published var lastResult: CleanupResult?
    @Published var log: [LogEntry] = CleanupLog.load()
    @Published var lastBackup: Date?
    @Published var backupChecked = false

    // Trascinamento (1.8.0)
    /// File trascinati su App o Icone cartelle, in attesa che la vista li prenda.
    @Published var pendingDrop: PendingDrop?
    /// Doppioni e file grandi cercati solo nelle cartelle trascinate.
    @Published var folderScan: FolderScan? { didSet { rebuildCandidates() } }
    @Published var folderScanning = false
    @Published var folderProgress = ""
    @Published var folderMessage: String?

    let organizer = OrganizerModel()
    let compressor = CompressModel()
    let renamer = RenameModel()
    let merger = MergeModel()
    let converter = ConvertModel()
    let photos = PhotosModel()
    let mail = MailModel()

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
                self.recordSpace()
            }
        }
    }

    func cancelScan() { flag.cancel() }

    /// Cerca doppioni e file grandi solo nelle cartelle (o file) trascinati. Legge soltanto.
    func startFolderScan(_ urls: [URL]) {
        guard !isScanning, !folderScanning, !isCleaning else { return }
        let roots = urls.filter { u in
            FileDrop.isFolder(u) ? Renamer.refusal(forRoot: u) == nil : !Safety.isProtected(u)
        }
        guard !roots.isEmpty else {
            folderMessage = urls.lazy.compactMap { ExternalDisk.refusal($0) }.first
                ?? "Queste cartelle sono di sistema o di un'app: non le guardo."
            return
        }
        folderMessage = roots.count < urls.count ? "Alcune cartelle di sistema o di app sono state lasciate fuori." : nil
        folderScanning = true
        folderProgress = "Avvio…"
        flag.reset()
        let flag = self.flag
        Task.detached(priority: .userInitiated) { [weak self] in
            let scanner = Scanner(isCancelled: { flag.isCancelled }, progress: { _, detail in
                Task { @MainActor [weak self] in self?.folderProgress = detail }
            })
            let result = scanner.scanFolders(roots)
            let cancelled = flag.isCancelled
            await MainActor.run { [weak self] in
                guard let self else { return }
                if !cancelled { self.folderScan = result }
                ReadIssues.shared.publish()
                self.folderScanning = false
            }
        }
    }

    func refreshPermissions() { fullDiskAccess = Safety.hasFullDiskAccess() }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Elementi selezionabili

    private func rebuildCandidates() {
        var c: [URL: CleanupItem] = [:]
        // Prima le cartelle trascinate, poi l'analisi completa (che ha i dati più completi, se c'è).
        if let fs = folderScan {
            for g in fs.duplicates {
                let keepName = g.files.first { $0.url == g.suggestedKeep }?.name ?? "l'originale"
                for f in g.files {
                    c[f.url] = CleanupItem(url: f.url, size: f.size, category: .duplicate,
                                           reason: "Copia identica di «\(keepName)» (\(g.files.count) copie in tutto)")
                }
            }
            for f in fs.large where c[f.url] == nil {
                c[f.url] = CleanupItem(url: f.url, size: f.size, category: .largeFile,
                                       reason: "Ultimo uso: \(Fmt.ago(f.lastActivity))")
            }
        }
        guard let r = report else { candidates = c; selected = selected.filter { c[$0] != nil }; return }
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
        (folderScan?.duplicates ?? report?.duplicates ?? []).forEach { selectCopies(of: $0) }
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
        ((report?.duplicates ?? []) + (folderScan?.duplicates ?? [])).filter { g in g.files.allSatisfy { selected.contains($0.url) } }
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
                self.folderScan?.remove(movedURLs)
                self.selected.subtract(movedURLs)
                self.lastResult = result
                self.isCleaning = false
                self.disk = DiskInfo.current()
                self.recordSpace()
            }
        }
    }

    // MARK: Ripristino

    // `log` è pubblicato: cambiarne una riga alla volta copia tutto il registro (decine di migliaia di righe)
    // e avvisa l'interfaccia a ogni modifica. Con 1.600 file e qualche cartella rinominata l'app restava
    // ferma con la rotellina (Ignazio, 2026-12-22). Ora si lavora su una copia e si salva una volta sola.

    @discardableResult
    func restore(_ entryID: UUID) -> String? {
        var l = log
        let err = Self.restore(entryID, in: &l)
        if err == nil { log = l; CleanupLog.save(l) }
        return err
    }

    private static func restore(_ entryID: UUID, in l: inout [LogEntry]) -> String? {
        guard let i = l.firstIndex(where: { $0.id == entryID }), !l[i].restored else { return nil }
        if let error = Cleaner.restore(l[i]) { return "\(l[i].name): \(error)" }
        l[i].restored = true
        // Cartella rinominata e rimessa com'era: i file dentro tornano sotto il nome di prima anche nel registro.
        if l[i].category == "Rinomina cartella" { relocate(&l, from: l[i].trashPath, to: l[i].originalPath, except: l[i].id) }
        return nil
    }

    /// Una cartella ha cambiato nome o posto: le righe del registro con file lì dentro seguono il nuovo percorso,
    /// così «Ripristina» continua a trovarli. Tocca solo il registro, non i file.
    func relocateLog(from old: String, to new: String, except: UUID? = nil) {
        var l = log
        Self.relocate(&l, from: old, to: new, except: except)
        log = l
        CleanupLog.save(l)
    }

    private static func relocate(_ l: inout [LogEntry], from old: String, to new: String, except: UUID? = nil) {
        guard old != new else { return }
        func swap(_ p: String) -> String { p.hasPrefix(old + "/") ? new + p.dropFirst(old.count) : p }
        for i in l.indices where !l[i].restored && l[i].id != except {
            l[i].originalPath = swap(l[i].originalPath)
            l[i].trashPath = swap(l[i].trashPath)
            l[i].replacementPath = l[i].replacementPath.map(swap)
        }
    }

    /// Registra le cartelle rinominate una alla volta, aggiornando le righe precedenti.
    func appendFolderRenames(_ entries: [LogEntry]) {
        guard !entries.isEmpty else { return }
        var l = log
        for e in entries {
            Self.relocate(&l, from: e.originalPath, to: e.trashPath)
            l.append(e)
        }
        log = l
        CleanupLog.save(l)
    }

    func restoreOperation(_ opID: UUID) -> [String] {
        var l = log
        // Dalla più recente alla più vecchia, come prima (ordine del registro).
        let ids = l.filter { $0.operationID == opID && !$0.restored }.map(\.id)
        let errors = ids.compactMap { Self.restore($0, in: &l) }
        log = l
        CleanupLog.save(l)
        return errors
    }
}
