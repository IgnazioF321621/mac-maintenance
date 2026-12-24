import Foundation
import SwiftUI
import Vision

/// Quanto devono somigliarsi due scatti per finire nello stesso gruppo.
enum PhotoPrecision: String, CaseIterable, Identifiable {
    case strict = "Quasi identiche", normal = "Molto simili", loose = "Stessa scena"
    var id: String { rawValue }
    var limit: Double {
        switch self {
        case .strict: return 0.2
        case .normal: return 0.35
        case .loose: return 0.5
        }
    }
}

enum PhotoCategory: String, CaseIterable, Identifiable {
    case similar = "Quasi uguali", blurry = "Sfocate", screenshots = "Screenshot", documents = "Documenti", videos = "Video"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .similar: return "square.on.square"
        case .blurry: return "camera.metering.unknown"
        case .screenshots: return "camera.viewfinder"
        case .documents: return "doc.text.viewfinder"
        case .videos: return "film"
        }
    }
    var explanation: String {
        switch self {
        case .similar: return "Scatti che si somigliano, fatti a meno di 10 minuti l'uno dall'altro. La stella indica quella che terrei: è un suggerimento."
        case .blurry: return "Foto che sembrano mosse o fuori fuoco. Il controllo può sbagliare con nebbia, buio o effetti voluti. Le preferite non compaiono."
        case .screenshots: return "Le immagini dello schermo, dalle più recenti."
        case .documents: return "Foto di fogli, scontrini e ricevute. Quelle importanti conviene salvarle in Documenti prima di toglierle da Foto."
        case .videos: return "Tutti i video, dal più pesante."
        }
    }
    /// Documenti e video si scelgono uno per uno: possono essere importanti.
    var canSelectAll: Bool { self == .blurry || self == .screenshots }
}

@MainActor
final class PhotosModel: ObservableObject {
    enum Phase { case idle, scanning, ready }

    @Published var phase: Phase = .idle
    @Published var denied = false
    @Published var done = 0
    @Published var total = 0
    @Published var cancelled = false
    @Published var category: PhotoCategory = .similar
    @Published var precision: PhotoPrecision = .normal { didSet { if oldValue != precision { regroup() } } }

    // Risultati già pronti per la vista: con migliaia di foto non vanno ricalcolati a ogni ridisegno.
    @Published private(set) var items: [PhotoItem] = []
    @Published private(set) var groups: [PhotoGroup] = []
    @Published private(set) var lists: [PhotoCategory: [PhotoItem]] = [:]

    // Eliminazione (1.12.0)
    struct DeleteResult: Equatable {
        var count = 0
        var bytes: Int64 = 0
        var refused = 0
        var userCancelled = false
        var error: String?
    }
    @Published private(set) var selected: Set<String> = []
    @Published var showDelete = false
    @Published private(set) var deleting = false
    @Published private(set) var deleteResult: DeleteResult?
    private let waitFlag = CancelFlag()

    private var prints: [String: VNFeaturePrintObservation] = [:]
    private let flag = CancelFlag()
    private var regroupRound = 0

    nonisolated static let window: TimeInterval = 600

    var photoCount: Int { items.filter { !$0.isVideo }.count }
    var videoCount: Int { items.count - photoCount }
    var totalBytes: Int64 { items.reduce(0) { $0 + ($1.bytes ?? 0) } }
    /// Foto di cui sul Mac non c'è nemmeno una miniatura.
    var notSeen: Int { items.filter { !$0.isVideo && !$0.screenshot && !$0.seen }.count }
    /// Foto viste, ma con una miniatura troppo piccola (o troppo uniforme) per dire se sono a fuoco.
    var notJudged: Int { items.filter { $0.seen && !$0.document && $0.sharpness == nil }.count }
    var unknownSize: Int { items.filter { $0.bytes == nil }.count }

    func count(_ c: PhotoCategory) -> Int { c == .similar ? groups.count : (lists[c]?.count ?? 0) }

    func bytes(_ c: PhotoCategory) -> Int64 {
        c == .similar ? groups.reduce(0) { $0 + $1.extraBytes } : (lists[c] ?? []).reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    func start() {
        guard phase != .scanning, !deleting else { return }
        selected = []
        phase = .scanning
        denied = false
        cancelled = false
        done = 0
        total = 0
        flag.reset()
        let flag = self.flag
        Task { [weak self] in
            guard await PhotoLibrary.askPermission() else {
                self?.denied = true
                self?.phase = (self?.items.isEmpty ?? true) ? .idle : .ready
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                PhotoScanner(isCancelled: { flag.isCancelled }, progress: { d, t in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .scanning else { return }
                        self.done = max(self.done, d)
                        self.total = t
                    }
                }).run()
            }.value
            self?.cancelled = flag.isCancelled
            self?.show(result)
        }
    }

    func cancel() { flag.cancel() }

    /// Mostra i risultati (usato anche dalla prova dell'interfaccia con foto finte).
    func show(_ result: PhotoScanResult) {
        items = result.items
        prints = result.prints
        let recent = Array(result.items.reversed())
        lists = [
            .blurry: result.items.filter { $0.blurry }.sorted { ($0.sharpness ?? 0) < ($1.sharpness ?? 0) },
            .screenshots: recent.filter { $0.screenshot },
            .documents: recent.filter { $0.document },
            .videos: recent.filter { $0.isVideo }.sorted { ($0.bytes ?? 0, $0.duration) > ($1.bytes ?? 0, $1.duration) },
        ]
        phase = .ready
        regroup()
    }

    // MARK: Scelta ed eliminazione

    var selectedItems: [PhotoItem] { items.filter { selected.contains($0.id) } }
    /// Gruppi di scatti quasi uguali in cui non resterebbe nessuna foto.
    var fullySelectedGroups: Int { groups.filter { g in g.items.allSatisfy { selected.contains($0.id) } }.count }

    func toggle(_ id: String) {
        guard !deleting else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func select(_ list: [PhotoItem]) {
        guard !deleting else { return }
        selected.formUnion(list.filter { !$0.favorite }.map { $0.id })
    }

    func deselect(_ list: [PhotoItem]) {
        guard !deleting else { return }
        selected.subtract(list.map { $0.id })
    }

    func clearSelection() { if !deleting { selected = [] } }

    func openDelete() {
        guard phase == .ready, !deleting, !selected.isEmpty else { return }
        deleteResult = nil
        showDelete = true
    }

    func stopWaiting() { waitFlag.cancel() }

    /// Passa a Foto le foto scelte. La conferma finale è quella di macOS.
    func deleteSelected() {
        guard phase == .ready, !deleting, !selected.isEmpty else { return }
        deleting = true
        waitFlag.reset()
        let ids = Array(selected)
        let flag = waitFlag
        Task { [weak self] in
            let out = await Task.detached(priority: .userInitiated) {
                await PhotoDeleter.delete(ids, giveUp: { flag.isCancelled })
            }.value
            self?.finish(out)
        }
    }

    private func finish(_ out: PhotoDeleter.Outcome) {
        let gone = items.filter { out.deleted.contains($0.id) }
        deleteResult = DeleteResult(count: gone.count, bytes: gone.reduce(0) { $0 + ($1.bytes ?? 0) },
                                    refused: out.refused, userCancelled: out.userCancelled, error: out.error)
        deleting = false
        guard !gone.isEmpty else { return }
        selected.subtract(out.deleted)
        // Le foto tolte escono subito dagli elenchi, senza rifare l'analisi.
        groups = groups.map { g in PhotoGroup(items: g.items.filter { !out.deleted.contains($0.id) }) }.filter { $0.items.count > 1 }
        show(PhotoScanResult(items: items.filter { !out.deleted.contains($0.id) }, prints: prints.filter { !out.deleted.contains($0.key) }))
    }

    func setGroups(_ g: [PhotoGroup]) { groups = g }

    private func regroup() {
        regroupRound += 1
        let round = regroupRound
        let prints = self.prints
        // Screenshot e fogli si somigliano sempre tra loro: hanno il loro elenco, qui farebbero solo confusione.
        let candidates = items.filter { !$0.isVideo && !$0.screenshot && !$0.document && $0.date != nil && prints[$0.id] != nil }
        let limit = precision.limit
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = PhotoMath.similarGroups(dates: candidates.map { $0.date ?? .distantPast }, limit: limit, window: Self.window) { a, b in
                guard let pa = prints[candidates[a].id], let pb = prints[candidates[b].id] else { return nil }
                var d: Float = 0
                do { try pa.computeDistance(&d, to: pb) } catch { return nil }
                return Double(d)
            }
            let groups = found.map { PhotoGroup(items: $0.map { candidates[$0] }) }.reversed()
            await MainActor.run { [weak self] in
                // Se nel frattempo è cambiata la precisione, vale solo l'ultimo calcolo.
                guard let self, self.regroupRound == round else { return }
                self.groups = Array(groups)
            }
        }
    }
}
