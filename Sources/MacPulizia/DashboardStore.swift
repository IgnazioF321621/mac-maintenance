import Foundation
import SwiftUI
import AppKit

/// Cosa resta salvato fra un'apertura e l'altra (1.13): l'ultima analisi e lo spazio libero di ogni giorno.
/// Tutto in locale, nella cartella di Neatnik dentro Application Support.
enum DashStore {
    /// Vero solo nell'app usata davvero: l'autotest e la prova dell'interfaccia non leggono e non scrivono nulla.
    nonisolated(unsafe) static var live = false

    private static var folder: URL { Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac", isDirectory: true) }
    static var reportURL: URL { folder.appendingPathComponent("ultima-analisi.json") }
    static var historyURL: URL { folder.appendingPathComponent("spazio-libero.json") }
    private static let queue = DispatchQueue(label: "neatnik.salvataggi", qos: .utility)

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func save(_ report: ScanReport) {
        guard live else { return }
        queue.async { write(report, to: reportURL) }
    }

    static func save(_ points: [SpacePoint]) {
        guard live else { return }
        queue.async { write(points, to: historyURL) }
    }

    static func loadHistory() -> [SpacePoint] {
        guard live, let d = try? Data(contentsOf: historyURL) else { return [] }
        return (try? JSONDecoder().decode([SpacePoint].self, from: d)) ?? []
    }

    /// L'ultima analisi, ricontrollata: resta solo ciò che c'è ancora ed è identico a quel giorno.
    static func loadReport() -> ScanReport? {
        guard live, let d = try? Data(contentsOf: reportURL),
              let r = try? JSONDecoder().decode(ScanReport.self, from: d) else { return nil }
        return refreshed(r)
    }

    /// Un file cambiato, spostato o tolto dopo l'analisi non deve più comparire: un doppione, per esempio,
    /// potrebbe non essere più una copia. Legge soltanto.
    static func refreshed(_ old: ScanReport) -> ScanReport {
        let fm = FileManager.default
        func same(_ f: FileEntry) -> Bool {
            var url = f.url
            url.removeAllCachedResourceValues()
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  v.isRegularFile == true, Int64(v.fileSize ?? -1) == f.size, !Safety.isCloudOnly(url) else { return false }
            guard let a = v.contentModificationDate, let b = f.modified else { return f.modified == nil }
            return abs(a.timeIntervalSince(b)) < 1
        }
        func exists(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }

        var r = old
        r.largeFiles = r.largeFiles.filter(same)
        for i in r.largeFiles.indices { r.largeFiles[i].lastUsed = Meta.lastUsed(r.largeFiles[i].url) ?? r.largeFiles[i].lastUsed }
        r.installers = r.installers.filter(same)
        r.duplicates = r.duplicates.compactMap { g in
            let left = g.files.filter(same)
            return left.count > 1 ? DuplicateGroup(size: g.size, files: left) : nil
        }
        r.caches = r.caches.filter { exists($0.url) }
        r.leftovers = r.leftovers.filter { exists($0.url) }
        r.apps = r.apps.filter { exists($0.url) }
        for i in r.apps.indices {
            r.apps[i].related = r.apps[i].related.filter { exists($0.url) }
            r.apps[i].lastUsed = Meta.lastUsed(r.apps[i].url) ?? r.apps[i].lastUsed
        }
        // Un'app installata dopo l'analisi potrebbe usare un «residuo»: in quel caso l'elenco non vale più.
        let known = Set(old.apps.map { $0.url.standardizedFileURL.path })
        let now = ["/Applications", Safety.home.path + "/Applications"].flatMap { dir in
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") }.map { dir + "/" + $0 }
        }
        if now.contains(where: { !known.contains($0) }) { r.leftovers = [] }
        return r
    }

    /// File sparsi in cima a Download e Scrivania. Solo i nomi, nessun file viene aperto.
    static func looseFiles() -> Int? {
        var n = 0, read = false
        for name in ["Downloads", "Desktop"] {
            let dir = Safety.home.appendingPathComponent(name)
            guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                                           options: [.skipsHiddenFiles]) else { continue }
            read = true
            n += items.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.count
        }
        return read ? n : nil
    }

    static func trashSize() -> Int64? {
        let trash = Safety.home.appendingPathComponent(".Trash")
        guard (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) != nil else { return nil }
        return Scanner(isCancelled: { false }, progress: { _, _ in }).directorySize(trash)
    }
}

/// I dati della Panoramica. Il calcolo si fa quando cambia qualcosa, non a ogni ridisegno.
@MainActor
final class DashModel: ObservableObject {
    @Published private(set) var state = DashState()
    @Published private(set) var hidden = DashHidden()

    private var input = DashInput()
    private let demo: Bool
    private var refreshing = false
    private var lastRefresh = Date.distantPast
    private static let hiddenKey = "panoramica.nascosti"

    init(demo: DashInput? = nil) {
        self.demo = demo != nil
        if let demo {
            input = demo
            hidden = demo.hidden
        } else if let d = UserDefaults.standard.data(forKey: Self.hiddenKey),
                  let h = try? JSONDecoder().decode(DashHidden.self, from: d) {
            hidden = h
        }
        rebuild()
    }

    /// Dati che l'app ha già: analisi, disco, backup.
    func update(from model: AppModel, report: ScanReport?) {
        guard !demo else { return }
        input.report = report
        input.disk = model.disk
        input.history = model.spaceHistory
        input.backupChecked = model.backupChecked
        input.lastBackup = model.lastBackup
        rebuild()
    }

    /// Dati da rileggere dal Mac, senza bloccare la finestra.
    func refresh(_ model: AppModel, force: Bool = false) {
        guard !demo, !refreshing, force || Date().timeIntervalSince(lastRefresh) > 30 else { return }
        refreshing = true
        lastRefresh = Date()
        // Prima della prima analisi non si guardano Download e Scrivania: macOS chiederebbe il permesso all'improvviso.
        let mayRead = model.report != nil || model.fullDiskAccess
        Task.detached(priority: .utility) {
            let battery = Health.battery()
            let updates = Health.cachedUpdates()
            let uptime = Health.uptimeDays
            let loose = mayRead ? DashStore.looseFiles() : nil
            let trash = mayRead ? DashStore.trashSize() : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.input.batteryPercent = battery?.percent
                self.input.batteryWorn = battery.map { ($0.condition ?? "Good") != "Good" || ($0.healthPercent ?? 100) < 80 } ?? false
                self.input.updates = updates.items
                self.input.updatesKnown = updates.checked != nil
                self.input.uptimeDays = uptime
                self.input.loose = loose
                self.refreshing = false
                model.recordSpace(loose: loose)
                if let trash, model.report != nil, model.report?.trashSize != trash { model.report?.trashSize = trash }
                self.update(from: model, report: model.report)
            }
        }
    }

    func postpone(_ k: DashKind) {
        hidden.until[k.rawValue] = Calendar.current.date(byAdding: .day, value: DashHidden.postponeDays, to: input.now)
        saveHidden()
    }
    func ignore(_ k: DashKind) { hidden.ignored.insert(k.rawValue); saveHidden() }
    func showAll() { hidden = DashHidden(); saveHidden() }

    private func saveHidden() {
        if !demo, let d = try? JSONEncoder().encode(hidden) { UserDefaults.standard.set(d, forKey: Self.hiddenKey) }
        rebuild()
    }

    private func rebuild() {
        if !demo { input.now = Date() }
        input.hidden = hidden
        state = DashState(input)
    }
}

extension AppModel {
    /// Segna lo spazio libero di oggi (un valore al giorno).
    func recordSpace(loose: Int? = nil) {
        guard DashStore.live, disk.total > 0 else { return }
        if spaceHistory.isEmpty { spaceHistory = DashStore.loadHistory() }
        spaceHistory = SpaceHistory.merged(spaceHistory, adding: SpacePoint(date: Date(), free: disk.available, total: disk.total, loose: loose))
        DashStore.save(spaceHistory)
    }

    /// All'apertura: ritrova l'ultima analisi, se non ce n'è già una nuova.
    func openSaved() {
        guard DashStore.live, !savedOpened else { return }
        savedOpened = true
        recordSpace()
        checkBackup()
        guard report == nil else { return }
        loadingSaved = true
        Task.detached(priority: .userInitiated) {
            let r = DashStore.loadReport()
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let r, self.report == nil, !self.isScanning { self.report = r }
                self.loadingSaved = false
            }
        }
    }

    /// Tornando nell'app: lo spazio può essere cambiato (Cestino svuotato, file scaricati).
    func refreshDisk() {
        guard !isScanning, !isCleaning else { return }
        disk = DiskInfo.current()
        recordSpace()
    }
}
