import Foundation
import SwiftUI

@MainActor
final class CompressModel: ObservableObject {
    enum Phase { case idle, scanning, ready, compressing }

    struct Summary {
        var done = 0
        var saved: Int64 = 0
        var failed: [(name: String, reason: String)] = []
        var interrupted = false
    }

    struct PreviewState: Identifiable {
        var id: URL { candidate.url }
        let candidate: CompCandidate
        var output: URL?
        var outputSize: Int64 = 0
        var error: String?
    }

    @Published var phase: Phase = .idle
    @Published var candidates: [CompCandidate] = []
    @Published var skipped: [CompSkipped] = []
    @Published var selected: Set<URL> = [] { didSet { selectionChanged() } }
    @Published var progressText = ""
    @Published var fraction: Double = 0
    @Published var filesExamined = 0
    @Published var cloudOnly = 0
    @Published var summary: Summary?
    @Published var showConfirm = false
    @Published var preview: PreviewState?

    private let flag = CancelFlag()

    /// I nomi dei file compressi, se non tengono quello originale.
    let names = OutputNames(section: .compress)
    private var namesPending = false

    init() { names.willChange = { [weak self] in self?.objectWillChange.send() } }

    /// «Seleziona tutti» cambia la scelta un file alla volta: i nomi si calcolano una volta sola, subito dopo.
    private func selectionChanged() {
        guard phase != .compressing, !namesPending else { return }
        namesPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.namesPending = false
            guard self.phase != .compressing else { return }
            self.names.choose(self.selectedItems.map { OutputNames.Source(url: $0.url, ext: Compressor.outputExtension($0)) })
        }
    }

    var busy: Bool { phase == .scanning || phase == .compressing }

    func items(_ kind: CompKind) -> [CompCandidate] { candidates.filter { $0.kind == kind } }
    var selectedItems: [CompCandidate] { candidates.filter { selected.contains($0.url) } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var selectedSaving: Int64 { selectedItems.reduce(0) { $0 + $1.saving } }
    var totalSaving: Int64 { candidates.reduce(0) { $0 + $1.saving } }

    func binding(_ url: URL) -> Binding<Bool> {
        Binding(get: { self.selected.contains(url) },
                set: { on in if on { self.selected.insert(url) } else { self.selected.remove(url) } })
    }

    // MARK: Ricerca

    /// Cartelle o file trascinati: si cerca solo lì (nil = tutto il Mac).
    @Published var scope: [URL]?
    /// Perché la cartella trascinata non si può usare.
    @Published var message: String?

    /// Arrivano file o cartelle trascinati: cerca solo lì. Per i file scelti a mano niente soglie minime.
    func scan(dropped urls: [URL]) {
        guard !busy else { return }
        let ok = urls.filter { !Safety.isProtected($0) }
        guard !ok.isEmpty else {
            message = urls.lazy.compactMap { ExternalDisk.refusal($0) }.first ?? "Queste cartelle sono di sistema o di un'app: non le guardo."
            return
        }
        scope = ok
        let onlyFiles = ok.allSatisfy { !FileDrop.isFolder($0) }
        scan(roots: ok, limits: onlyFiles ? .tiny : CompressScanner.Limits())
    }

    /// Torna a cercare in tutto il Mac.
    func clearScope() {
        guard !busy else { return }
        scope = nil
        candidates = []; skipped = []; selected = []; summary = nil
        phase = .idle
    }

    func scan(roots: [URL]? = nil, limits: CompressScanner.Limits = CompressScanner.Limits()) {
        guard !busy else { return }
        phase = .scanning
        message = nil
        summary = nil
        progressText = "Cerco i file…"
        flag.reset()
        let flag = self.flag
        let roots = roots ?? scope ?? CompressScanner.defaultRoots()
        let filesOnly = roots.allSatisfy { !FileDrop.isFolder($0) }
        let lim = filesOnly ? CompressScanner.Limits.tiny : limits
        Task.detached(priority: .userInitiated) { [weak self] in
            let r = await CompressScanner.scan(roots: roots, limits: lim, isCancelled: { flag.isCancelled }) { text in
                Task { @MainActor [weak self] in self?.progressText = text }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.candidates = r.candidates
                ReadIssues.shared.publish()
                self.skipped = r.skipped
                self.filesExamined = r.filesExamined
                self.cloudOnly = r.cloudOnly
                self.names.clear()
                self.selected = []
                self.phase = .ready
            }
        }
    }

    func cancel() { flag.cancel() }

    // MARK: Anteprima

    func makePreview(_ c: CompCandidate) {
        preview = PreviewState(candidate: c)
        Task.detached(priority: .userInitiated) { [weak self] in
            var state = PreviewState(candidate: c)
            do {
                let url = try await Compressor.preview(c)
                state.output = url
                state.outputSize = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0)
            } catch {
                state.error = error.localizedDescription
            }
            let result = state
            await MainActor.run { [weak self] in
                if self?.preview?.candidate.url == c.url { self?.preview = result }
            }
        }
    }

    func closePreview() {
        if let out = preview?.output { try? FileManager.default.removeItem(at: out) }
        preview = nil
    }

    // MARK: Compressione

    func compress(into app: AppModel) {
        let items = selectedItems
        guard !items.isEmpty, !busy, !names.preparing else { return }
        let given = names.names
        phase = .compressing
        summary = nil
        fraction = 0
        flag.reset()
        let flag = self.flag
        let opID = UUID()
        Task.detached(priority: .userInitiated) { [weak self] in
            var summary = Summary()
            for (i, c) in items.enumerated() {
                if flag.isCancelled { summary.interrupted = true; break }
                let label = "\(i + 1) di \(items.count) · \(c.name)"
                await MainActor.run { [weak self] in
                    self?.progressText = label
                    self?.fraction = 0
                }
                let out = await Compressor.process(c, newBase: given[c.url], operationID: opID, isCancelled: { flag.isCancelled }) { f in
                    Task { @MainActor [weak self] in self?.fraction = f }
                }
                if let entry = out.entry {
                    summary.done += 1
                    summary.saved += max(c.size - out.newSize, 0)
                    await MainActor.run { [weak self] in
                        app.log.append(entry)
                        CleanupLog.save(app.log)
                        self?.candidates.removeAll { $0.url == c.url }
                        self?.selected.remove(c.url)
                    }
                } else {
                    if out.error == "Interrotto" { summary.interrupted = true; break }
                    summary.failed.append((c.name, out.error ?? "motivo sconosciuto"))
                }
            }
            Compressor.clearWorkDir()
            let done = summary
            await MainActor.run { [weak self] in
                self?.summary = done
                self?.phase = .ready
                self?.selectionChanged()
                app.disk = DiskInfo.current()
            }
        }
    }
}
