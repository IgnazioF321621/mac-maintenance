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
        guard phase != .scanning else { return }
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
