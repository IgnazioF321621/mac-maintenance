import Foundation
import SwiftUI
import ServiceManagement

@MainActor
final class MailModel: ObservableObject {
    enum Phase: Equatable { case idle, reading, ready, moving, undoing }

    /// Le scelte per ogni casella, salvate: la volta dopo la posta nuova segue le stesse regole.
    struct Settings: Codable, Equatable {
        var tree: MailTree = .numbered
        var scope: MailScope = .inboxArchive
        var keepDays = 30
        var rules: [MailRule] = []
        var merges: [MailMerge] = []
        /// La casella in cui portare le mail; nil = restano in questa.
        var into: String? = nil
        /// Si muove solo ciò che ha una regola: per le caselle dei genitori, dove si scelgono i mittenti propri.
        var onlyRules = false
        /// Ciò che non si riconosce va in «1. INBOX» della casella di destinazione, invece di restare.
        var restToTray = false
        /// La posta nuova si smista da sola mentre Neatnik e Mail sono aperti.
        var auto = false
        /// Da sola sposta anche le mail non lette. Facoltativo: le scelte salvate prima non ce l'hanno.
        var autoUnread: Bool? = nil
        /// Una cartella per ogni mittente: rientrano anche le mail già in cartella, se una regola dice dove vanno.
        var perSender: Bool? = nil
        /// Anche le mail inviate vanno nella cartella del destinatario.
        var withSent: Bool? = nil
        /// La prova con poche mail è riuscita: si può riordinare tutto.
        var trialOK = false
    }

    struct Folder: Identifiable, Equatable {
        var id: String { path }
        let path: String
        let isNew: Bool
        let groups: [MailGroup]
        var count: Int { groups.reduce(0) { $0 + $1.messages.count } }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var activity = ""
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published var error: String?
    @Published var info: String?
    @Published private(set) var needsAutomation = false
    /// macOS nega la lettura della cartella di Mail.
    @Published private(set) var needsDisk = false
    @Published private(set) var accounts: [MailAccount] = []
    @Published private(set) var accountID: String?
    @Published private(set) var settings = Settings()
    @Published private(set) var skipped = 0

    // Pronti per la vista: con migliaia di mail non vanno ricalcolati a ogni ridisegno.
    @Published private(set) var folders: [Folder] = []
    @Published private(set) var staying: [MailGroup] = []
    @Published private(set) var movableCount = 0
    @Published private(set) var senders: [MailSender] = []
    @Published private(set) var heavy: [MailMsg] = []
    @Published private(set) var oldUnread = 0
    /// Copie in più della stessa mail nella stessa cartella.
    @Published private(set) var copies: [MailMsg] = []
    /// Cartelle che Mail non ha creato: vanno fatte a mano.
    @Published private(set) var missingFolders: [String] = []
    @Published private(set) var runs: [MailRun] = []

    private var messages: [MailMsg] = []
    private var boxes: [MailBox] = []
    private var movable: [MailMsg] = []
    private var all: [String: Settings] = [:]
    private let flag = CancelFlag()
    private var round = 0
    /// Nella prova dell'interfaccia non si salva nulla.
    private let demo: Bool

    static let trialSize = 5
    /// Le copie si mettono da parte a gruppi, così Mail ha il tempo di mandarle al server.
    static let copiesSize = 100

    nonisolated static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pulizia Mac", isDirectory: true)
    }
    nonisolated static var settingsURL: URL { support.appendingPathComponent("regole-posta.json") }
    nonisolated static var logURL: URL { support.appendingPathComponent("registro-posta.json") }
    nonisolated static var inventoryURL: URL { ChatHandoff.folder.appendingPathComponent(MailHandoff.inventoryName) }
    nonisolated static var proposalURL: URL { ChatHandoff.folder.appendingPathComponent(MailHandoff.proposalName) }

    init(demo: Bool = false) {
        self.demo = demo
        guard !demo else { return }
        all = Self.load([String: Settings].self, Self.settingsURL) ?? [:]
        runs = Self.load([MailRun].self, Self.logURL) ?? []
    }

    var busy: Bool { phase == .reading || phase == .moving || phase == .undoing }
    var account: MailAccount? { accounts.first { $0.id == accountID } }
    /// La casella in cui finiscono le mail di quella scelta.
    var target: MailAccount? { settings.into.flatMap { id in accounts.first { $0.id == id } } ?? account }
    var crossing: Bool { target?.id != account?.id }
    /// Che cosa succederà con le scelte di adesso, in parole semplici.
    var summary: String {
        let s = settings, from = "«\(account?.name ?? "")»"
        let what = switch s.scope {
        case .inbox: "la Posta in arrivo di \(from)"
        case .inboxArchive: "la Posta in arrivo e l'archivio di \(from)"
        case .all: "tutta la posta di \(from), anche quella già in cartella"
        }
        let folders = switch s.tree {
        case .mine: "nelle cartelle che hai già"
        case .numbered: "in cartelle numerate come Documenti"
        case .simple: "in due cartelle, «Documenti» e «Newsletter»"
        }
        var out = "Riordino \(what), \(folders)" + (crossing ? " di «\(target?.name ?? "")»." : ".")
        if s.perSender == true { out += " Chi ti ha scritto almeno due volte ha la sua cartella." }
        if s.withSent == true && !s.onlyRules { out += " Le mail che hai inviato vanno nella cartella di chi le ha ricevute." }
        if s.keepDays > 0 { out += " Gli ultimi \(s.keepDays) giorni restano in arrivo." }
        if crossing && s.onlyRules { out += " Sposto solo i mittenti che scegli tu." }
        else if crossing && s.restToTray { out += " Le mail che non riconosco vanno in «\(MailSorter.tray)»." }
        else { out += " Le mail che non riconosco restano dove sono." }
        if !crossing && !s.merges.isEmpty { out += s.merges.count == 1 ? " In più sposto una cartella intera." : " In più sposto \(s.merges.count) cartelle intere." }
        return out
    }
    var existingFolders: [String] { Self.folders(of: target?.id, in: boxes) }
    nonisolated private static func folders(of account: String?, in boxes: [MailBox]) -> [String] {
        boxes.filter { $0.account == account && $0.kind == .user }.map(\.path)
    }
    /// La casella con più cartelle tue: è il «posto unico» proposto per le altre.
    private var hub: String? {
        let count = Dictionary(grouping: boxes.filter { $0.kind == .user }, by: \.account).mapValues(\.count)
        return accounts.filter { !Self.isParent($0.name) }.max { (count[$0.id] ?? 0) < (count[$1.id] ?? 0) }.flatMap { (count[$0.id] ?? 0) > 0 ? $0.id : nil }
    }
    nonisolated static func isParent(_ name: String) -> Bool {
        ["mamma", "papà", "papa", "genitori"].contains { name.lowercased().precomposedStringWithCanonicalMapping.contains($0) }
    }
    /// L'ultimo riordino chiesto da te nella casella aperta: il suo elenco si vede sotto i pulsanti.
    var lastRun: MailRun? { runs.first { $0.account == accountID && $0.auto != true } }
    var toMove: Int { folders.reduce(0) { $0 + $1.count } }
    var chatPhrase: String { "Leggi \(MailHandoff.inventoryName) in PuliziaMac/organizza e scrivi la proposta di cartelle per la posta «\(account?.name ?? "")»." }

    // MARK: Lettura

    func start() {
        guard !busy else { return }
        phase = .reading
        activity = "Chiedo a Mail quali caselle hai…"
        error = nil; info = nil; needsAutomation = false; needsDisk = false
        Task { [weak self] in await self?.reload() }
    }

    func wrongFolder(_ name: String) {
        error = "Hai scelto «\(name)». Serve la cartella «Mail» che si apre da sola nella finestra."
    }

    private func reload() async {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<([MailAccount], MailIndex.Content), Error> in
            Result { (try MailMover.accounts(), try MailIndex.read()) }
        }.value
        switch result {
        case .failure(let e):
            show(e)
            phase = messages.isEmpty ? .idle : .ready
        case .success(let (found, content)):
            show(accounts: found, content: content)
        }
    }

    private func show(_ e: Error) {
        needsAutomation = false; needsDisk = false
        if let f = e as? MailMover.Failure { error = f.text; needsAutomation = f.denied }
        else if let f = e as? MailIndex.Failure { error = f.text; needsDisk = f.denied }
        else { error = e.localizedDescription }
    }

    /// Mostra la posta letta (usato anche dalla prova dell'interfaccia con mail finte).
    func show(accounts found: [MailAccount], content: MailIndex.Content) {
        messages = content.messages
        boxes = content.boxes
        skipped = content.skipped
        let byAccount = Dictionary(grouping: messages, by: \.account)
        accounts = found.compactMap { a in
            guard let list = byAccount[a.id] else { return nil }
            var a = a
            a.addresses.formUnion(MailSorter.writers(list))
            a.count = list.count
            a.bytes = list.reduce(0) { $0 + $1.size }
            return a
        }
        phase = .ready
        activity = ""
        if accounts.isEmpty { error = "Non trovo mail di iCloud o Gmail nell'app Mail." }
        if account == nil { accountID = nil; folders = []; staying = []; senders = []; heavy = []; copies = [] } else { rebuild() }
    }

    func choose(_ id: String) {
        guard !busy else { return }
        accountID = id
        settings = all[id] ?? Settings()
        // Chi ha già le sue cartelle parte da quelle.
        if all[id] == nil {
            let own = Self.folders(of: id, in: boxes)
            if Self.isParent(account?.name ?? "") {
                settings.into = hub
                settings.onlyRules = true
                settings.tree = .numbered
                settings.keepDays = 0
            } else if let hub, hub != id {
                settings.into = hub
                settings.restToTray = true
                settings.keepDays = 0
            } else if !own.isEmpty {
                // Cartelle già numerate come in Documenti («7. PERSONALE»): si completa quell'albero.
                let numbered = own.contains { $0.range(of: #"^\d+\. "#, options: .regularExpression) != nil }
                settings.tree = numbered ? .numbered : .mine
            }
        }
        missingFolders = []
        info = nil; error = nil
        rebuild()
    }

    func update(_ change: (inout Settings) -> Void) {
        guard !busy, let id = accountID else { return }
        change(&settings)
        all[id] = settings
        save(all, Self.settingsURL)
        rebuild()
    }

    /// Le mail già portate da una casella all'altra, secondo il registro. Quelle riportate indietro si possono portare di nuovo.
    nonisolated private static func gone(_ runs: [MailRun], from: String, to: String) -> Set<String> {
        guard from != to else { return [] }
        return Set(runs.filter { $0.account == from && $0.target == to }.flatMap { $0.undoable.map(\.key) })
    }

    /// Cosa si può muovere e dove andrebbe. Vale per la proposta a schermo e per lo smistamento automatico.
    nonisolated private static func propose(_ messages: [MailMsg], account: MailAccount, to: String, settings s: Settings, existing: [String], gone: Set<String> = [], auto: Bool = false) -> ([MailMsg], [MailGroup]) {
        let cross = to != account.id
        let there = messages.filter { $0.account == to }
        let merges = cross ? [] : s.merges
        // Ciò che Neatnik ha già portato di là non si porta di nuovo, anche se l'indice di Mail non lo mostra ancora.
        let already = cross ? gone.union(there.map(\.key)) : []
        // Da sola non tocca mai ciò che è già in cartella: se sposti una mail a mano, resta dove l'hai messa.
        let scope: MailScope = auto ? (s.scope == .all ? .inboxArchive : s.scope) : s.perSender == true ? .all : s.scope
        var movable = MailSorter.movable(messages, account: account, scope: scope, keepDays: s.keepDays, merges: merges, already: already)
        let habits = MailSorter.habits(there)
        let own = s.perSender == true && s.tree == .numbered && !s.onlyRules
            ? MailSorter.ownFolders(there.filter { !$0.kind.isSystem } + (cross ? movable : []), habits: habits, existing: existing, mine: account.addresses) : [:]
        var groups = MailSorter.plan(movable, rules: s.rules, tree: s.tree, existing: existing, habits: habits, merges: merges, own: own,
                                     cross: cross, ideas: !s.onlyRules, rest: cross && s.restToTray ? MailSorter.tray : "")
        if s.withSent == true && !s.onlyRules {
            let sent = MailSorter.sentPlan(messages, account: account, rules: s.rules, habits: habits, existing: existing, keepDays: s.keepDays, already: already)
            movable += sent.flatMap(\.messages)
            groups += sent
        }
        return (movable, groups)
    }

    /// Ricalcola la proposta fuori dal filo principale; vale solo l'ultimo calcolo.
    private func rebuild() {
        guard let account else { return }
        round += 1
        let gone = Self.gone(runs, from: account.id, to: target?.id ?? account.id)
        let round = self.round, messages = self.messages, s = settings, existing = existingFolders, to = target?.id ?? account.id
        Task.detached(priority: .userInitiated) { [weak self] in
            let mine = messages.filter { $0.account == account.id }
            let received = mine.filter { !$0.kind.isSystem && !account.addresses.contains($0.address) }
            let (movable, groups) = Self.propose(messages, account: account, to: to, settings: s, existing: existing, gone: gone)
            let folders = Dictionary(grouping: groups.filter { !$0.folder.isEmpty }, by: \.folder)
                .map { Folder(path: $0.key, isNew: !existing.contains($0.key), groups: $0.value) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            let senders = MailSorter.senders(received)
            let copies = MailSorter.copies(mine, account: account)
            let heavy = Array(received.filter { $0.size >= 5_000_000 }.sorted { $0.size > $1.size }.prefix(100))
            let limit = Date().addingTimeInterval(-365 * 86_400)
            let unread = received.filter { !$0.read && $0.date < limit }.count
            await MainActor.run { [weak self] in
                guard let self, self.round == round else { return }
                self.movable = movable
                self.movableCount = movable.count
                self.folders = folders
                self.staying = groups.filter { $0.folder.isEmpty }
                self.senders = senders
                self.copies = copies
                self.heavy = heavy
                self.oldUnread = unread
            }
        }
    }

    // MARK: Scelte

    /// Tutte le mail di un mittente in una cartella ("" = restano dove sono). Vince sulle regole di Claude per lo stesso mittente.
    func assign(_ address: String, to folder: String) {
        let clean = folder.isEmpty ? "" : MailSorter.folder(folder)
        guard let clean else { error = "Questo nome di cartella non va bene: al massimo tre livelli, per esempio «PERSONALE/Viaggi»."; return }
        error = nil
        update { s in
            s.rules.removeAll { $0.mittente == address }
            s.rules.append(MailRule(mittente: address, cartella: clean))
        }
    }

    /// «È mia»: il mittente va nella cartella che gli si adatta meglio, che poi si può cambiare.
    func claim(_ g: MailGroup) {
        let there = messages.filter { $0.account == target?.id }
        let idea = MailSorter.habits(there)[g.address]
            ?? MailSorter.localFolder(address: g.address, name: g.name, subjects: g.messages.prefix(8).map(\.subject), bulk: false, tree: settings.tree, existing: existingFolders)
        assign(g.address, to: idea.isEmpty ? MailSorter.tray : idea)
    }

    /// Tutte le mail di una cartella in un'altra (anche nuova).
    func merge(_ from: String, into to: String) {
        guard existingFolders.contains(from), let clean = MailSorter.folder(to) else { error = "Questo nome di cartella non va bene, per esempio «FINANZA/Banca X»."; return }
        let target = MailSorter.reuse(clean, existing: existingFolders)
        guard !MailSorter.isLocked(target), !MailSorter.isLocked(from) else {
            error = "Le cartelle dentro «Rate in corso» restano come le hai sistemate tu."
            return
        }
        guard target != from, !settings.merges.contains(where: { $0.da == target }), !settings.merges.contains(where: { $0.a == from }) else {
            error = "Queste due cartelle non si possono unire così."
            return
        }
        error = nil
        update { s in
            s.merges.removeAll { $0.da == from }
            s.merges.append(MailMerge(da: from, a: target))
        }
    }

    func removeMerge(_ m: MailMerge) { update { s in s.merges.removeAll { $0 == m } } }

    // MARK: Claude in chat

    func export() {
        guard phase == .ready, let account else { return }
        do {
            var inv = MailHandoff.inventory(movable.filter { $0.kind != .sent }, account: account, tree: settings.tree, existing: existingFolders,
                                            habits: MailSorter.habits(messages.filter { $0.account == target?.id }))
            if settings.perSender == true {
                inv.istruzioni += MailHandoff.perSender
                inv.cartelleDocumenti = MailHandoff.documentFolders()
            }
            try MailHandoff.write(inv, to: ChatHandoff.folder)
            info = "Elenco pronto. Ora copia la frase e scrivila a Claude nella chat del progetto."
            error = nil
        } catch { self.error = "Non riesco a scrivere l'elenco: \(error.localizedDescription)" }
    }

    func importProposal() {
        guard phase == .ready, let id = accountID else { return }
        guard let data = try? Data(contentsOf: Self.proposalURL) else {
            error = "Non trovo ancora la proposta di Claude. Aspetta che ti dica che è pronta, poi riprova."
            return
        }
        do {
            let p = try MailHandoff.read(data, account: id)
            update { s in
                // Le regole di prima restano, tranne quelle che la proposta riscrive.
                let new = Set(p.rules.map { $0.mittente + "|" + ($0.oggetto ?? "") })
                s.rules.removeAll { new.contains($0.mittente + "|" + ($0.oggetto ?? "")) }
                s.rules += p.rules
                s.merges.removeAll { m in p.merges.contains { $0.da == m.da } }
                s.merges += p.merges
                // Le regole dei mittenti non devono toccare le mail già sistemate a mano: le cartelle intere si spostano con le unioni.
                if s.scope == .all { s.scope = .inboxArchive }
            }
            error = nil
            info = "Proposta caricata: \(p.rules.count) regole" + (p.merges.isEmpty ? "." : " e \(p.merges.count) cartelle da unire.") + (p.refused > 0 ? " \(p.refused) scartate perché il mittente o la cartella non vanno bene." : "")
        } catch { show(error) }
    }

    // MARK: Riordino

    func stop() { flag.cancel() }

    /// Il nome nell'elenco delle mail spostate: per quelle inviate conta a chi hai scritto.
    private static func shown(_ m: MailMsg) -> String? {
        m.kind == .sent ? "Inviata a \(m.to.first ?? "?")" : m.name.isEmpty ? nil : m.name
    }

    /// Cartella per mittente e posta inviata cambiano molto: prima di «Sposta tutte» e dello smistamento automatico si rifà la prova.
    func choosePerSender(_ on: Bool) { update { $0.perSender = on; if on { $0.trialOK = false } } }
    func chooseSent(_ on: Bool) { update { $0.withSent = on; if on { $0.trialOK = false } } }

    /// `trial`: solo poche mail, per controllare insieme che tutto vada bene.
    func move(trial: Bool) {
        guard phase == .ready, let account, !folders.isEmpty, trial || settings.trialOK else { return }
        var chosen: [(MailMsg, String)] = []
        // La prova prende una mail per cartella, così si controllano più destinazioni.
        if trial {
            // Se ci sono mail inviate, una si prova sempre.
            let sent = folders.lazy.compactMap { f in f.groups.first { $0.sent }?.messages.first.map { ($0, f.path) } }.first
            for f in folders.prefix(Self.trialSize - (sent == nil ? 0 : 1)) { if let m = f.groups.first(where: { !$0.sent })?.messages.first { chosen.append((m, f.path)) } }
            if let sent { chosen.append(sent) }
        } else {
            for f in folders { for g in f.groups { for m in g.messages { chosen.append((m, f.path)) } } }
        }
        let moves = chosen.map { m, to in
            MailMove(id: UUID(), row: m.id, from: m.box, to: to, address: m.address, subject: m.subject, key: m.key, state: .failed, arrived: m.date, name: Self.shown(m))
        }
        let wanted = Set(moves.map(\.to)), into = target?.id ?? account.id
        let create = MailSorter.toCreate(wanted, existing: Set(existingFolders))
        phase = .moving
        flag.reset()
        error = nil; info = nil; missingFolders = []
        done = 0; total = moves.count
        activity = create.isEmpty ? "Sposto le mail…" : "Creo le cartelle in Mail…"
        Task { [weak self] in
            guard let self else { return }
            if !create.isEmpty {
                // Dopo una rinomina l'indice può avere ancora i nomi vecchi: con dati superati non si crea e non si sposta nulla.
                let check = MailSorter.unexpected(create, existing: self.existingFolders)
                switch await Task.detached(operation: { Result { try MailMover.present(check, account: into) } }).value {
                case .failure(let e): self.show(e); self.phase = .ready; return
                case .success(let stale) where !stale.isEmpty:
                    self.error = "L'elenco che ho letto non coincide con le cartelle di Mail (per esempio «\(stale[0])»). Non ho spostato nulla. Chiudi e riapri Mail, aspetta un minuto e premi «Rileggi la posta»."
                    self.phase = .ready
                    return
                case .success: break
                }
                let r = await Task.detached { Result { try MailMover.createFolders(create, account: into) } }.value
                switch r {
                case .failure(let e): self.show(e); self.phase = .ready; return
                case .success(let missing):
                    if !missing.isEmpty { self.missingFolders = missing; self.phase = .ready; return }
                }
                self.activity = "Sposto le mail…"
            }
            let run = MailRun(id: UUID(), date: Date(), account: account.id, accountName: account.name, into: into, moves: moves)
            let stopped = await self.perform(run)
            await self.check(run.id, trial: trial, stopped: stopped)
        }
    }

    /// La prima volta se ne spostano poche, per guardarle insieme.
    var nextCopies: Int { min(copies.count, runs.contains { $0.copies == true && $0.account == accountID && $0.movedCount > 0 } ? Self.copiesSize : Self.trialSize) }

    /// Mette le copie doppie in «Da eliminare». Non elimina nulla e lascia sempre una mail al suo posto.
    func setAsideCopies() {
        guard phase == .ready, let account, nextCopies > 0 else { return }
        let own = Self.folders(of: account.id, in: boxes)
        let to = MailSorter.reuse(MailSorter.bin, existing: own)
        let moves = copies.prefix(nextCopies).map { m in
            MailMove(id: UUID(), row: m.id, from: m.box, to: to, address: m.address, subject: m.subject, key: m.key, state: .failed, arrived: m.date, name: Self.shown(m))
        }
        phase = .moving
        flag.reset()
        error = nil; info = nil; missingFolders = []
        done = 0; total = moves.count
        activity = "Metto da parte le copie…"
        Task { [weak self] in
            guard let self else { return }
            if !own.contains(to) {
                switch await Task.detached(operation: { Result { try MailMover.createFolders([to], account: account.id) } }).value {
                case .failure(let e): self.show(e); self.phase = .ready; return
                case .success(let missing):
                    if !missing.isEmpty { self.missingFolders = missing; self.phase = .ready; return }
                }
            }
            let run = MailRun(id: UUID(), date: Date(), account: account.id, accountName: account.name, into: account.id, copies: true, moves: moves)
            let stopped = await self.perform(run)
            await self.check(run.id, trial: false, stopped: stopped)
        }
    }

    /// Sposta a piccoli gruppi. Prima di ogni gruppo il registro dice già cosa sta per succedere:
    /// anche se il Mac si spegne a metà, si può annullare. Restituisce true se si è fermato prima della fine.
    private func perform(_ run: MailRun) async -> Bool {
        runs.insert(run, at: 0)
        let account = run.account, into = run.target
        let batches = Dictionary(grouping: run.moves.indices, by: { run.moves[$0].from + "→" + run.moves[$0].to }).values
            .sorted { $0[0] < $1[0] }
            .flatMap { l in stride(from: 0, to: l.count, by: 10).map { Array(l[$0..<min($0 + 10, l.count)]) } }
        var troubles = 0
        for b in batches {
            if flag.isCancelled { return true }
            guard set(run.id, b, Array(repeating: (.asked, nil), count: b.count)) else {
                error = "Non riesco a scrivere il registro, quindi non sposto altro."
                return true
            }
            let part = b.map { run.moves[$0] }
            let r = await Task.detached { Result { try MailMover.move(part.map { ($0.row, $0.address) }, account: account, into: into, from: part[0].from, to: part[0].to) } }.value
            switch r {
            case .failure(let e):
                // Non si sa quali siano partite: restano «chiesto» e il controllo finale le cerca.
                show(e)
                return true
            case .success(let list):
                _ = set(run.id, b, list.map { o in
                    switch o {
                    case .ok: return (.moved, nil)
                    case .incerta: return (.asked, nil)
                    case .manca: return (.failed, "Mail non la trova più in quella cartella")
                    case .diversa: return (.failed, "Il mittente non corrisponde: non l'ho toccata")
                    case .errore: return (.failed, "Mail ha dato un errore")
                    }
                })
                troubles = list.contains(.ok) ? 0 : troubles + 1
                done += b.count
                // Tre gruppi di fila senza successi: qualcosa non va, meglio fermarsi.
                if troubles >= 3 { error = "Mail non sta spostando le mail: mi sono fermato."; return true }
            }
        }
        return false
    }

    private func set(_ run: UUID, _ indices: [Int], _ states: [(MailMove.State, String?)]) -> Bool {
        guard let r = runs.firstIndex(where: { $0.id == run }) else { return false }
        for (i, s) in zip(indices, states) { runs[r].moves[i].state = s.0; runs[r].moves[i].note = s.1 }
        return save(runs, Self.logURL)
    }

    /// Rilegge la posta e controlla che le mail siano davvero arrivate, senza fidarsi della sola risposta di Mail.
    private func check(_ id: UUID, trial: Bool, stopped: Bool) async {
        activity = "Controllo che le mail siano arrivate…"
        let problem = error
        guard let r = runs.firstIndex(where: { $0.id == id }) else { phase = .ready; return }
        let asked = runs[r].undoable
        var missing = asked
        var content: MailIndex.Content?
        for _ in 0..<6 where !missing.isEmpty {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            content = await Task.detached { try? MailIndex.read() }.value
            if let c = content { missing = MailUndo.find(asked, in: c.messages, account: runs[r].target, copies: runs[r].copies == true).missing }
        }
        let lost = Set(missing.map(\.id))
        let arrived = asked.count - lost.count
        for i in runs[r].moves.indices where runs[r].moves[i].state == .asked && !lost.contains(runs[r].moves[i].id) { runs[r].moves[i].state = .moved }
        save(runs, Self.logURL)
        let failed = runs[r].moves.count - asked.count
        // Tra caselle diverse si controllano due cose in più: la data di arrivo e le copie rimaste nella casella di partenza.
        var redated = 0, copies = 0
        if let c = content, runs[r].target != runs[r].account {
            redated = MailUndo.find(asked, in: c.messages, account: runs[r].target).found.filter { f in
                f.move.arrived.map { abs($0.timeIntervalSince(f.msg.date)) > 86_400 } ?? false
            }.count
            let keys = Set(asked.map(\.key))
            copies = c.messages.filter { $0.account == runs[r].account && !$0.kind.isSystem && keys.contains($0.key) }.count
        }
        let extra = copies > 0 ? " Nella casella di partenza \(copies == 1 ? "ne resta una copia" : "restano \(copies) copie"): Neatnik non le porterà due volte." : ""
        if let content { show(accounts: accounts, content: content) } else { phase = .ready }
        activity = ""
        error = problem
        if redated > 0 {
            info = nil
            error = "Le mail sono arrivate, ma \(redated) hanno preso la data di oggi. Meglio non spostare le altre: annulla questo riordino, qui sotto."
            if settings.trialOK { update { $0.trialOK = false; $0.auto = false } }
        } else if trial && arrived == runs[r].moves.count && arrived > 0 {
            info = "Prova riuscita: \(arrived) mail al loro posto. Sono elencate al passo «Riordina»: guardale in Mail\(runs[r].target != runs[r].account ? ", anche su iPhone, e controlla che la data sia quella giusta" : "") e, se ti va bene, sposta le altre." + extra
            update { $0.trialOK = true }
        } else {
            info = (runs[r].copies == true ? "\(arrived) copie messe in «\(MailSorter.bin)»" : "\(arrived) mail al loro posto")
                + (missing.isEmpty ? "" : ", \(missing.count) che non ritrovo ancora nella cartella nuova")
                + (failed > 0 ? ", \(failed) non spostate" : "") + (stopped ? ". Mi sono fermato prima della fine." : ".") + extra
        }
    }

    // MARK: Smistamento automatico

    /// Quando è passato l'ultima volta, per mostrarlo.
    @Published private(set) var lastAuto: Date?
    private var autoTimer: Timer?

    /// Un passaggio poco dopo l'apertura e poi ogni 15 minuti. Se Mail è chiusa non la apre: aspetta il giro dopo.
    func startAuto() {
        guard !demo, autoTimer == nil else { return }
        let t = Timer(timeInterval: 900, repeats: true) { [weak self] _ in Task { @MainActor [weak self] in self?.autoSort() } }
        RunLoop.main.add(t, forMode: .common)
        autoTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.autoSort() }
    }

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    /// Neatnik si apre da sola all'accensione del Mac: serve allo smistamento automatico.
    func setOpensAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
            self.error = "macOS non me lo permette da qui: aggiungi Neatnik a mano in Impostazioni di Sistema > Generali > Elementi login."
        }
        objectWillChange.send()
    }

    func autoSort() {
        guard !busy, all.values.contains(where: { $0.auto && $0.trialOK }), MailMover.isMailOpen() else { return }
        let before = phase
        phase = .reading
        activity = "Smisto la posta nuova…"
        flag.reset()
        Task { [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .utility) { () -> Result<([MailAccount], MailIndex.Content), Error> in
                Result { (try MailMover.accounts(), try MailIndex.read()) }
            }.value
            // Un giro andato male non disturba: si riprova al prossimo.
            guard case .success(let (found, content)) = result else { self.phase = before; self.activity = ""; return }
            var last: MailIndex.Content? = content
            for var a in found {
                a.addresses.formUnion(MailSorter.writers(content.messages.filter { $0.account == a.id }))
                let a = a
                guard let s = self.all[a.id], s.auto, s.trialOK, !self.flag.isCancelled else { continue }
                let to = s.into ?? a.id
                guard to == a.id || found.contains(where: { $0.id == to }) else { continue }
                let existing = Self.folders(of: to, in: content.boxes), gone = Self.gone(self.runs, from: a.id, to: to)
                let (_, groups) = await Task.detached(priority: .utility) { Self.propose(content.messages, account: a, to: to, settings: s, existing: existing, gone: gone, auto: true) }.value
                let known = Set(existing)
                // Da sola usa solo cartelle che ci sono già, e nella stessa casella aspetta che la mail sia stata letta.
                let moves = groups.filter { known.contains($0.folder) }.flatMap { g in
                    g.messages.filter { to != a.id || $0.read || s.autoUnread == true }.map { m in
                        MailMove(id: UUID(), row: m.id, from: m.box, to: g.folder, address: m.address, subject: m.subject, key: m.key, state: .failed, arrived: m.date, name: Self.shown(m))
                    }
                }.prefix(200)
                guard !moves.isEmpty else { continue }
                self.phase = .moving
                self.done = 0; self.total = moves.count
                let run = MailRun(id: UUID(), date: Date(), account: a.id, accountName: a.name, into: to, auto: true, moves: Array(moves))
                let stopped = await self.perform(run)
                last = nil
                if stopped { break }
            }
            self.lastAuto = Date()
            if last == nil {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                last = await Task.detached { try? MailIndex.read() }.value
            }
            if let last { self.show(accounts: found, content: last) } else { self.phase = before; self.activity = "" }
        }
    }

    // MARK: Annulla

    /// Riporta le mail dove stavano. Le cartelle create restano: se sono vuote si possono togliere da Mail.
    func undo(_ run: MailRun) {
        guard !busy, !run.undoable.isEmpty else { return }
        phase = .undoing
        flag.reset()
        error = nil; info = nil
        done = 0; total = run.undoable.count
        activity = "Cerco le mail da riportare indietro…"
        // Altrimenti al giro dopo lo smistamento automatico le sposterebbe di nuovo.
        if var s = all[run.account], s.auto {
            s.auto = false
            all[run.account] = s
            if accountID == run.account { settings = s }
            save(all, Self.settingsURL)
        }
        Task { [weak self] in
            guard let self else { return }
            let read = await Task.detached { Result { try MailIndex.read() } }.value
            guard case .success(let content) = read else {
                if case .failure(let e) = read { self.show(e) }
                self.phase = self.messages.isEmpty ? .idle : .ready
                return
            }
            let (found, missing) = MailUndo.find(run.undoable, in: content.messages, account: run.target, copies: run.copies == true)
            self.total = found.count
            self.activity = "Riporto le mail al loro posto…"
            var back = 0
            let groups = Dictionary(grouping: found, by: { $0.move.to + "→" + $0.move.from }).values
            outer: for g in groups {
                for start in stride(from: 0, to: g.count, by: 10) {
                    if self.flag.isCancelled { break outer }
                    let part = Array(g[start..<min(start + 10, g.count)])
                    let r = await Task.detached { Result { try MailMover.move(part.map { ($0.msg.id, $0.move.address) }, account: run.target, into: run.account, from: part[0].move.to, to: part[0].move.from) } }.value
                    guard case .success(let list) = r else {
                        if case .failure(let e) = r { self.show(e) }
                        break outer
                    }
                    if let i = self.runs.firstIndex(where: { $0.id == run.id }) {
                        let ok = Set(zip(part, list).filter { $0.1 == .ok }.map { $0.0.move.id })
                        for k in self.runs[i].moves.indices where ok.contains(self.runs[i].moves[k].id) { self.runs[i].moves[k].state = .restored }
                        back += ok.count
                        self.save(self.runs, Self.logURL)
                    }
                    self.done += part.count
                }
            }
            self.info = "\(back) mail riportate dove stavano" + (missing.isEmpty ? "." : ". \(missing.count) non le ho trovate nella cartella in cui le avevo messe: non le ho toccate.")
            let problem = self.error
            self.activity = "Rileggo la posta…"
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self.reload()
            if let problem { self.error = problem }
        }
    }

    // MARK: File

    nonisolated private static func load<T: Decodable>(_ t: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(t, from: $0) }
    }

    @discardableResult
    private func save<T: Encodable>(_ value: T, _ url: URL) -> Bool {
        guard !demo else { return true }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic])
            // Contiene mittenti e oggetti: leggibile solo da te.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }
}
