import Foundation
import SwiftUI

@MainActor
final class OrganizerModel: ObservableObject {
    enum Phase { case idle, collecting, ready, asking, applying }

    @Published var folder: OrgFolder = .all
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
    /// Gruppi di file simili (solo archivio unico): si sceglie quale tenere, gli altri vanno nel Cestino.
    @Published var similar: [SimilarGroup] = []
    /// Cartelle già esistenti in Download e Scrivania (solo archivio unico).
    @Published var dirs: [OrgDir] = []

    var root: URL { folder.url }
    var unified: Bool { folder == .all }
    /// File che andranno nel Cestino perché in un gruppo di simili è stato scelto un altro file.
    var discardedIDs: Set<Int> {
        var out = Set<Int>()
        let inWhole = Set(files.filter { wholeDir($0) != nil }.map { $0.id })
        for g in similar { if let k = g.keep { out.formUnion(g.members.filter { $0 != k && !inWhole.contains($0) }) } }
        return out
    }
    func wholeDir(_ f: OrgFile) -> OrgDir? {
        guard let id = f.dirID, let d = dirs.first(where: { $0.id == id }), d.mode == .whole else { return nil }
        return d
    }
    /// Il file come verrà spostato: se la sua cartella si sposta intera prende argomento della cartella e sottocartelle.
    func effective(_ f: OrgFile) -> OrgFile {
        Archive.effective(f, dirs: dirs)
    }
    var included: [OrgFile] {
        let d = discardedIDs
        return files.filter { !d.contains($0.id) }.map(effective).filter { $0.include }
    }
    var toTrash: [OrgFile] { let d = discardedIDs; return files.filter { d.contains($0.id) } }
    func file(id: Int) -> OrgFile? { files.first { $0.id == id } }

    struct MiniNode: Identifiable { var id: String { mini }; let mini: String; let indices: [Int]; var dirIndices: [Int] = [] }
    struct MacroNode: Identifiable { var id: String { macro }; let macro: String; let minis: [MiniNode] }

    /// macro → mini → indici dei file (e delle cartelle spostate intere)
    var tree: [MacroNode] {
        let d = discardedIDs
        struct Key: Hashable { let macro: String; let mini: String }
        var fileMap: [Key: [Int]] = [:]
        var dirMap: [Key: [Int]] = [:]
        for i in files.indices where !d.contains(files[i].id) && wholeDir(files[i]) == nil {
            fileMap[Key(macro: files[i].macro, mini: files[i].mini), default: []].append(i)
        }
        for i in dirs.indices where dirs[i].mode == .whole && !dirs[i].tooBig {
            dirMap[Key(macro: dirs[i].macro, mini: dirs[i].mini), default: []].append(i)
        }
        let keys = Set(fileMap.keys).union(dirMap.keys)
        let macros = Set(keys.map { $0.macro }).sorted { a, b in
            if a == "Da smistare" { return false }
            if b == "Da smistare" { return true }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        return macros.map { macro in
            let minis = keys.filter { $0.macro == macro }.map { $0.mini }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            return MacroNode(macro: macro, minis: minis.map { mini in
                let k = Key(macro: macro, mini: mini)
                return MiniNode(mini: mini, indices: (fileMap[k] ?? []).sorted { files[$0].display < files[$1].display },
                                dirIndices: dirMap[k] ?? [])
            })
        }
    }

    var estimate: Double { ClaudeClient.estimateCost(files: files, withExcerpt: includeExcerpt) }

    // MARK: 1. Raccolta e regole locali

    func collect(log: [LogEntry]) {
        phase = .collecting
        message = nil
        lastResult = nil
        claudeUsed = false
        similar = []
        dirs = []
        let folderURL = root
        let all = unified
        Task.detached(priority: .userInitiated) {
            let c = all ? Archive.collect(log: log) : Organizer.collect(in: folderURL)
            let groups = all ? Archive.localSimilar(c.files.filter { f in
                f.dirID.map { c.dirs.indices.contains($0) && c.dirs[$0].mode == .split } ?? true }) : []
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.files = c.files
                self.similar = groups
                self.dirs = c.dirs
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
        let folderName = unified ? "Download, Scrivania e Documenti (archivio unico: tutto andrà in Documenti)" : folder.rawValue
        let startTopics: [String: Set<String>] = unified ? Archive.existingTopics().mapValues { Set($0) } : [:]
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
            var existing = startTopics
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
        let snapshot = files, choice = folder, withExcerpt = includeExcerpt, groups = similar, folders = dirs
        progress = "Preparo l'elenco per Claude…"
        Task.detached(priority: .userInitiated) {
            let r = ChatHandoff.export(files: snapshot, folderChoice: choice, withExcerpt: withExcerpt, similar: groups, dirs: folders)
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch r {
                case .success(let url):
                    self.exportedURL = url
                    self.message = "Elenco pronto: \(Fmt.shortPath(url)). Ora scrivi a Claude nella chat del progetto: «\(choice == .all ? "Ho esportato l'elenco per l'archivio unico" : "Ho esportato l'elenco della cartella \(choice.rawValue)"), preparami la proposta». Quando Claude ha finito, clicca «Importa la proposta di Claude»."
                case .failure(let e):
                    self.message = "Non sono riuscito a scrivere l'elenco: \(e.text)"
                }
            }
        }
    }

    func importFromChat() {
        let r = ChatHandoff.importProposal(from: ChatHandoff.proposalURL(folder), into: &files, similar: &similar, dirs: &dirs, folderChoice: folder)
        switch r {
        case .success(let res):
            claudeUsed = res.applied > 0
            var text = "Proposta di Claude importata: \(res.applied) file assegnati."
            if res.notCovered > 0 { text += " \(res.notCovered) file restano con la proposta locale." }
            if res.dirs > 0 { text += " \(res.dirs) cartelle esistenti sistemate." }
            if res.similarGroups > 0 { text += " Claude ha trovato \(res.similarGroups) gruppi di file simili: scegli tu quale tenere." }
            if !res.unknown.isEmpty { text += " \(res.unknown.count) nomi ignorati perché non sono nella cartella." }
            message = text
        case .failure(let e):
            message = e.text
        }
    }

    // MARK: 3. Spostamento

    /// Lo spettacolo animato in corso (anteprima o spostamento vero), mostrato in un foglio.
    @Published var show: MoveShow?

    /// Anteprima animata: simula gli spostamenti senza toccare nessun file.
    func startPreview() {
        let s = MoveShow(mode: .preview, toMove: included, toTrash: unified ? toTrash : [], unified: unified,
                         folder: folder, byClaude: claudeUsed)
        show = s
        s.runPreview()
    }

    func closeShow() {
        show?.stop()
        show = nil
    }

    func apply(into app: AppModel) {
        let toMove = included
        let trash = unified ? toTrash : []
        guard !toMove.isEmpty || !trash.isEmpty else { return }
        phase = .applying
        show?.stop()
        let live = MoveShow(mode: .live, toMove: toMove, toTrash: trash, unified: unified, folder: folder, byClaude: claudeUsed)
        show = live
        let pace = live.pace
        let rootURL = root
        let all = unified
        let opID = UUID()
        // Cartelle per argomento create dai riordini precedenti (dal registro): se restano vuote, vanno nel Cestino.
        let earlierDirs: Set<URL> = all ? Self.riordinoDirs(app.log) : []
        Task.detached(priority: .userInitiated) { [weak self] in
            // 1. I file simili scartati vanno nel Cestino (annotati, si possono ripristinare).
            let trashed = Cleaner.run(trash.map { CleanupItem(url: $0.url, size: $0.size, category: .similar, reason: "Simile a un altro file") },
                                      operationID: opID) { i, name in
                Task { @MainActor [weak self] in
                    self?.progress = "Cestino \(i + 1) di \(trash.count) · \(name)"
                    live.launch(i)
                }
                pace.wait()
            }
            // 2. Gli altri vanno nel loro argomento.
            let progress: (Int, String) -> Void = { i, name in
                Task { @MainActor [weak self] in
                    self?.progress = "Sposto \(i + 1) di \(toMove.count) · \(name)"
                    live.launch(trash.count + i)
                }
                pace.wait()
            }
            var result = all ? Archive.apply(toMove, operationID: opID, progress: progress)
                             : Organizer.apply(toMove, root: rootURL, operationID: opID, progress: progress)
            if all { Archive.removeEmptyDirs(earlierDirs) }
            let trashedCount = trashed.moved.count
            result.failed.append(contentsOf: trashed.failed)
            let allMoved = trashed.moved + result.moved
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: allMoved)
                CleanupLog.save(app.log)
                guard let self else { return }
                self.lastResult = result
                self.lastTrashed = trashedCount
                let gone = Set(allMoved.map { $0.originalPath })
                let failedPaths = Set(result.failed.map { $0.item.url.path })
                let movedIDs = Set(toMove.filter { !failedPaths.contains($0.url.path) }.map { $0.id })
                // Tolgo dall'elenco i file spostati (e quelli che erano già al loro posto).
                self.files.removeAll { gone.contains($0.url.path) || (all && movedIDs.contains($0.id)) }
                let ids = Set(self.files.map { $0.id })
                let dirsLeft = Set(self.files.compactMap { $0.dirID })
                self.dirs = self.dirs.filter { $0.tooBig || dirsLeft.contains($0.id) }
                self.similar = self.similar.compactMap { g in
                    var g = g
                    g.members = g.members.filter { ids.contains($0) }
                    if let k = g.keep, !ids.contains(k) { g.keep = nil }
                    return g.members.count > 1 ? g : nil
                }
                self.phase = .ready
                let topics = Set(toMove.filter { !failedPaths.contains($0.url.path) }.map { $0.macro }).count
                var text = "\(result.moved.count) file spostati in \(topics) argomenti."
                if trashedCount > 0 { text += " \(trashedCount) file simili nel Cestino." }
                if !result.failed.isEmpty { text += " \(result.failed.count) lasciati dove erano (dettagli nella pagina Organizza)." }
                // Lascio finire gli ultimi voli prima del riepilogo.
                DispatchQueue.main.asyncAfter(deadline: .now() + MoveShow.flightTime + 0.1) {
                    live.finish(summary: text)
                }
            }
        }
    }
    @Published var lastTrashed = 0

    /// Le cartelle in cui i riordini (non annullati) hanno messo dei file.
    static func riordinoDirs(_ log: [LogEntry]) -> Set<URL> {
        Set(log.filter { $0.category == "Riordino" && !$0.restored }
            .map { URL(fileURLWithPath: $0.trashPath).deletingLastPathComponent().standardizedFileURL })
    }

    /// Mette nel Cestino le cartelle per argomento create dall'app in Download e Scrivania
    /// che ora sono vuote. Solo quelle, solo se vuote.
    func removeEmptyFolders(log: [LogEntry]) {
        let dirs = Self.riordinoDirs(log)
        Task.detached(priority: .userInitiated) {
            let n = Archive.removeEmptyDirs(dirs)
            await MainActor.run { [weak self] in
                self?.message = n > 0 ? "Messe nel Cestino \(n) cartelle vuote create dai riordini precedenti in Download e Scrivania."
                                      : "Nessuna cartella vuota creata dall'app in Download e Scrivania."
            }
        }
    }

    static func dollars(_ d: Double) -> String {
        d < 0.01 ? "meno di 1 centesimo di dollaro" : String(format: "circa %.2f $", d)
    }
}
