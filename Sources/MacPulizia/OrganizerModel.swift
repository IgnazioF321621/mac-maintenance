import Foundation
import SwiftUI

@MainActor
final class OrganizerModel: ObservableObject {
    enum Phase { case idle, collecting, ready, asking, applying }

    @Published var folder: OrgFolder = .downloads
    @Published var files: [OrgFile] = []
    @Published var phase: Phase = .idle
    @Published var skippedCloud = 0
    @Published var skippedOther = 0
    @Published var includeExcerpt = true
    @Published var hasKey = KeychainStore.load() != nil
    @Published var progress = ""
    @Published var message: String?
    @Published var lastResult: CleanupResult?
    @Published var spent: Double = 0
    @Published var claudeUsed = false
    @Published var showApplyConfirm = false
    @Published var exportedURL: URL?

    var root: URL { folder.url }
    var included: [OrgFile] { files.filter { $0.include } }

    struct MiniNode: Identifiable { var id: String { mini }; let mini: String; let indices: [Int] }
    struct MacroNode: Identifiable { var id: String { macro }; let macro: String; let minis: [MiniNode] }

    /// macro → mini → indici dei file
    var tree: [MacroNode] {
        let byMacro = Dictionary(grouping: files.indices, by: { files[$0].macro })
        return byMacro.keys.sorted { a, b in
            if a == "Da smistare" { return false }
            if b == "Da smistare" { return true }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }.map { macro in
            let byMini = Dictionary(grouping: byMacro[macro]!, by: { files[$0].mini })
            return MacroNode(macro: macro, minis: byMini.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                .map { MiniNode(mini: $0, indices: byMini[$0]!.sorted { files[$0].name < files[$1].name }) })
        }
    }

    var estimate: Double { ClaudeClient.estimateCost(files: files, withExcerpt: includeExcerpt) }

    // MARK: 1. Raccolta e regole locali

    func collect() {
        phase = .collecting
        message = nil
        lastResult = nil
        claudeUsed = false
        let folderURL = root
        Task.detached(priority: .userInitiated) {
            let c = Organizer.collect(in: folderURL)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = c.files
                self.skippedCloud = c.skippedCloud
                self.skippedOther = c.skippedOther
                self.phase = .ready
            }
        }
    }

    // MARK: 2. Proposta di Claude (facoltativa)

    func saveKey(_ key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        hasKey = KeychainStore.save(k)
        message = hasKey ? "Chiave salvata nel Portachiavi." : "Non sono riuscito a salvare la chiave."
    }

    func forgetKey() {
        KeychainStore.delete()
        hasKey = false
    }

    func askClaude() {
        guard let key = KeychainStore.load() else { hasKey = false; return }
        phase = .asking
        message = nil
        let snapshot = files
        let withExcerpt = includeExcerpt
        let folderName = folder.rawValue
        Task.detached(priority: .userInitiated) { [weak self] in
            var working = snapshot
            if withExcerpt {
                for i in working.indices {
                    let name = working[i].name
                    await MainActor.run { [weak self] in self?.progress = "Leggo le prime righe: \(name)" }
                    working[i].excerpt = Organizer.excerpt(for: working[i].url)
                }
            }
            let client = ClaudeClient(apiKey: key)
            var existing: [String: Set<String>] = [:]
            var total = ClaudeClient.Usage()
            var errorText: String?
            let batches = stride(from: 0, to: working.count, by: ClaudeClient.batchSize).map {
                Array(working[$0..<min($0 + ClaudeClient.batchSize, working.count)])
            }
            for (n, batch) in batches.enumerated() {
                await MainActor.run { [weak self] in
                    self?.progress = "Claude sta proponendo gli argomenti… gruppo \(n + 1) di \(batches.count)"
                }
                do {
                    let (map, usage) = try await client.categorize(folder: folderName, files: batch,
                                                                   existing: existing, withExcerpt: withExcerpt)
                    total.input += usage.input
                    total.output += usage.output
                    for f in batch {
                        guard let pair = map[f.id], let idx = working.firstIndex(where: { $0.id == f.id }) else { continue }
                        let (macro, mini) = pair
                        working[idx].macro = macro
                        working[idx].mini = mini
                        working[idx].byClaude = true
                        existing[macro, default: []].insert(mini)
                    }
                } catch {
                    errorText = error.localizedDescription
                    break
                }
            }
            let result = working
            let cost = total.cost
            let err = errorText
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = result
                self.spent += cost
                self.claudeUsed = result.contains { $0.byClaude }
                self.message = err.map { "Claude non ha completato: \($0) I file rimasti hanno la proposta locale." }
                    ?? "Proposta di Claude pronta. Costo effettivo: \(Self.dollars(cost))."
                self.phase = .ready
            }
        }
    }

    // MARK: 2b. Claude in chat (con l'abbonamento, senza chiave)

    func exportForChat() {
        let snapshot = files, choice = folder, withExcerpt = includeExcerpt
        progress = "Preparo l'elenco per Claude…"
        Task.detached(priority: .userInitiated) {
            let r = ChatHandoff.export(files: snapshot, folderChoice: choice, withExcerpt: withExcerpt)
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch r {
                case .success(let url):
                    self.exportedURL = url
                    self.message = "Elenco pronto: \(Fmt.shortPath(url)). Ora scrivi a Claude nella chat del progetto: «Ho esportato l'elenco della cartella \(choice.rawValue), preparami la proposta». Quando Claude ha finito, clicca «Importa la proposta di Claude»."
                case .failure(let e):
                    self.message = "Non sono riuscito a scrivere l'elenco: \(e.text)"
                }
            }
        }
    }

    func importFromChat() {
        let r = ChatHandoff.importProposal(from: ChatHandoff.proposalURL(folder), into: &files, folderChoice: folder)
        switch r {
        case .success(let res):
            claudeUsed = res.applied > 0
            var text = "Proposta di Claude importata: \(res.applied) file assegnati."
            if res.notCovered > 0 { text += " \(res.notCovered) file restano con la proposta locale." }
            if !res.unknown.isEmpty { text += " \(res.unknown.count) nomi ignorati perché non sono nella cartella." }
            message = text
        case .failure(let e):
            message = e.text
        }
    }

    // MARK: 3. Spostamento

    func apply(into app: AppModel) {
        let toMove = included
        guard !toMove.isEmpty else { return }
        phase = .applying
        let rootURL = root
        let opID = UUID()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Organizer.apply(toMove, root: rootURL, operationID: opID) { i, name in
                Task { @MainActor [weak self] in self?.progress = "Sposto \(i + 1) di \(toMove.count) · \(name)" }
            }
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: result.moved)
                CleanupLog.save(app.log)
                guard let self else { return }
                self.lastResult = result
                let moved = Set(result.moved.map { $0.originalPath })
                self.files.removeAll { moved.contains($0.url.path) }
                self.phase = .ready
            }
        }
    }

    static func dollars(_ d: Double) -> String {
        d < 0.01 ? "meno di 1 centesimo di dollaro" : String(format: "circa %.2f $", d)
    }
}
