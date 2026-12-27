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
        /// Divide per mittente anche le mail che sono già in una cartella. Senza, ciò che è in ordine non si tocca.
        var refile: Bool? = nil
        /// Partecipa a «Tutte le caselle». Senza una scelta: sì, tranne le caselle dei genitori.
        var included: Bool? = nil
        /// Anche le mail inviate vanno nella cartella del destinatario.
        var withSent: Bool? = nil
        /// Le prime mail sono arrivate bene: da qui in poi si procede a gruppi più grandi.
        var trialOK = false
    }

    struct Folder: Identifiable, Equatable {
        var id: String { path }
        let path: String
        let isNew: Bool
        let groups: [MailGroup]
        var count: Int { groups.reduce(0) { $0 + $1.messages.count } }
    }

    /// Il lavoro da fare in una casella.
    struct Job {
        let account: MailAccount
        let into: MailAccount
        let settings: Settings
        let existing: [String]
        let folders: [Folder]
        let staying: [MailGroup]
        let movable: [MailMsg]
        let copies: [MailMsg]
        var count: Int { folders.reduce(0) { $0 + $1.count } }
    }

    /// Com'è andato l'ultimo riordino, per dirlo in una frase.
    struct Outcome: Equatable {
        var moved = 0, folders = 0, copies = 0
        /// Mail rimaste dov'erano o non ancora ritrovate.
        var left = 0
        var stopped = false
        var runs: [UUID] = []
    }

    @Published private(set) var phase: Phase = .idle
    /// Mail è rimasta indietro: si aspetta che finisca.
    @Published private(set) var waiting = false
    @Published private(set) var outcome: Outcome?
    @Published private(set) var jobs: [Job] = []
    @Published private(set) var activity = ""
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published var error: String?
    @Published var info: String?
    /// Risposte alle scelte fatte nelle opzioni.
    @Published var notice: String?
    /// Il riordino si è fermato per un problema, ma si può riprendere da dove era.
    @Published private(set) var halted = false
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
    /// Cartelle che Mail non ha creato: vanno fatte a mano.
    @Published private(set) var missingFolders: [String] = []
    @Published private(set) var runs: [MailRun] = []

    private var messages: [MailMsg] = []
    private var boxes: [MailBox] = []
    private var movable: [MailMsg] = []
    /// Quanti lavori ha in coda Mail, e quanti se ne accettano: di norma pochi, di più se si riprova dopo un blocco.
    private var pending: Int?
    private var calm = 20
    private var hurry = false
    /// Le mail arrivavano con la data sbagliata: non si insiste.
    private var wrongDates = false
    /// Quanto dura un secondo di attesa: le prove lo accorciano.
    var second: UInt64 = 1_000_000_000
    private var all: [String: Settings] = [:]
    private let flag = CancelFlag()
    private var round = 0
    /// Nella prova dell'interfaccia non si salva nulla.
    private let demo: Bool

    /// Prima poche mail; se arrivano bene, a gruppi più grandi, aspettando ogni volta che Mail abbia finito.
    static let firstGroup = 5, group = 50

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
    var everything: Bool { accountID == nil }
    var copies: Int { jobs.reduce(0) { $0 + $1.copies.count } }
    /// Che cosa succederà, in parole semplici.
    var summary: String {
        let used = jobs.map(\.settings)
        if !everything && settings.onlyRules { return "In questa casella sposto solo la posta dei mittenti che scegli tu. Il resto non si tocca." }
        var out = used.contains { $0.tree == .numbered } || used.isEmpty ? "Ogni mail va nella cartella di chi te l'ha mandata." : "Ogni mail va nella sua cartella."
        if used.contains(where: { $0.withSent == true && !$0.onlyRules }) { out += " Quelle che hai scritto tu vanno nella cartella di chi le ha ricevute." }
        let days = Set(used.filter { !$0.onlyRules }.map(\.keepDays)).filter { $0 > 0 }
        if let d = days.max() { out += " Quelle degli ultimi \(d) giorni restano in arrivo." }
        if used.contains(where: { $0.refile == true }) { out += " Divido anche quelle che sono già in una cartella." }
        if used.contains(where: { $0.restToTray && !$0.onlyRules && $0.into != nil }) { out += " Quelle che non riconosco vanno in «\(MailSorter.tray)»." }
        return out + " Non elimino niente."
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
    var toMove: Int { folders.reduce(0) { $0 + $1.count } }
    var chatPhrase: String { "Leggi \(MailHandoff.inventoryName) in PuliziaMac/organizza e scrivi la proposta di cartelle per la posta «\(account?.name ?? "")»." }

    // MARK: Lettura

    func start() {
        guard !busy else { return }
        phase = .reading
        outcome = nil; halted = false; notice = nil
        activity = "Guardo la tua posta…"
        error = nil; info = nil; needsAutomation = false; needsDisk = false
        Task { [weak self] in await self?.reload() }
    }

    /// Chi ha già usato la sezione trova subito la sua posta. Se Mail è chiusa non la apre.
    func startIfKnown() {
        guard !demo, phase == .idle, error == nil, !all.isEmpty, MailMover.isMailOpen() else { return }
        start()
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
        pending = content.pending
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
        if account == nil { accountID = nil }
        if let id = accountID { settings = effective(id) }
        rebuild()
    }

    /// nil = tutte le caselle insieme.
    func choose(_ id: String?) {
        guard !busy else { return }
        accountID = id
        settings = id.map(effective) ?? Settings()
        missingFolders = []
        info = nil; error = nil; outcome = nil; notice = nil; halted = false
        rebuild()
    }

    /// Le scelte di una casella: quelle fatte da te, oppure quelle più adatte.
    private func effective(_ id: String) -> Settings {
        if let s = all[id] { return s }
        var s = Settings()
        let own = Self.folders(of: id, in: boxes)
        if Self.isParent(accounts.first { $0.id == id }?.name ?? "") {
            s.into = hub
            s.onlyRules = true
            s.keepDays = 0
        } else if let hub, hub != id {
            s.into = hub
            s.keepDays = 0
        } else if !own.isEmpty {
            // Chi ha già le sue cartelle parte da quelle; se sono numerate come in Documenti si completa quell'albero.
            s.tree = own.contains { $0.range(of: #"^\d+\. "#, options: .regularExpression) != nil } ? .numbered : .mine
        }
        return s
    }

    func isIncluded(_ a: MailAccount) -> Bool { effective(a.id).included ?? !Self.isParent(a.name) }

    /// Una casella esclusa segue solo i mittenti scelti da te; una dei genitori, se la includi, si riordina nelle sue cartelle.
    func include(_ a: MailAccount, _ on: Bool) {
        guard !busy else { return }
        var s = effective(a.id)
        s.included = on
        if Self.isParent(a.name) {
            s.onlyRules = !on
            s.into = on ? nil : hub
        }
        all[a.id] = s
        save(all, Self.settingsURL)
        if accountID == a.id { settings = s }
        rebuild()
    }

    /// Le caselle escluse, per dirlo sotto la scelta.
    var excluded: [MailAccount] { accounts.filter { !isIncluded($0) } }

    func update(_ change: (inout Settings) -> Void) {
        guard !busy, let id = accountID else { return }
        outcome = nil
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
        let refile = s.refile == true && !auto
        let scope: MailScope = auto ? (s.scope == .all ? .inboxArchive : s.scope) : refile ? .all : s.scope
        var movable = MailSorter.movable(messages, account: account, scope: scope, keepDays: s.keepDays, merges: merges, already: already)
        // La stessa mail due volte nella casella di partenza: di là ne arriva una sola.
        if cross { var seen = Set<String>(); movable = movable.filter { seen.insert($0.key).inserted } }
        let habits = MailSorter.habits(there)
        let own = s.tree == .numbered && !s.onlyRules
            ? MailSorter.ownFolders(there.filter { !$0.kind.isSystem && !MailSorter.isBin($0.box) } + (cross ? movable : []), habits: habits, existing: existing, mine: account.addresses, refile: refile) : [:]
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
        round += 1
        let round = self.round, messages = self.messages, runs = self.runs
        // Con «Tutte» le caselle escluse contano solo se hai scelto dei mittenti.
        var list: [(account: MailAccount, into: MailAccount, settings: Settings, existing: [String])] = []
        for a in accounts where accountID == nil || a.id == accountID {
            var s = effective(a.id)
            if accountID == nil && !isIncluded(a) {
                guard s.rules.contains(where: { !$0.cartella.isEmpty }) else { continue }
                s.onlyRules = true
            }
            let into = s.into.flatMap { id in accounts.first { $0.id == id } } ?? a
            list.append((a, into, s, Self.folders(of: into.id, in: boxes)))
        }
        // Prima le caselle che restano nelle loro cartelle: quando arrivano le altre, i posti sono già in ordine.
        list.sort { ($0.account.id == $0.into.id ? 0 : 1) < ($1.account.id == $1.into.id ? 0 : 1) }
        Task.detached(priority: .userInitiated) { [weak self] in
            var jobs: [Job] = [], coming: [String: Set<String>] = [:]
            for (a, into, s, existing) in list {
                let cross = into.id != a.id
                let copies = cross || s.onlyRules ? [] : MailSorter.copies(messages, account: a)
                let aside = Set(copies.map(\.id))
                // La stessa mail arrivata in due caselle si porta una volta sola.
                let gone = Self.gone(runs, from: a.id, to: into.id).union(cross ? coming[into.id] ?? [] : [])
                let (movable, groups) = Self.propose(aside.isEmpty ? messages : messages.filter { !aside.contains($0.id) }, account: a, to: into.id, settings: s, existing: existing, gone: gone)
                let folders = Dictionary(grouping: groups.filter { !$0.folder.isEmpty }, by: \.folder)
                    .map { Folder(path: $0.key, isNew: !existing.contains($0.key), groups: $0.value) }
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                if cross { coming[into.id, default: []].formUnion(folders.flatMap { $0.groups.flatMap { $0.messages.map(\.key) } }) }
                jobs.append(Job(account: a, into: into, settings: s, existing: existing, folders: folders, staying: groups.filter { $0.folder.isEmpty }, movable: movable, copies: copies))
            }
            let ids = Dictionary(list.map { ($0.account.id, $0.account.addresses) }, uniquingKeysWith: { a, _ in a })
            let received = messages.filter { m in !m.kind.isSystem && ids[m.account].map { !$0.contains(m.address) } ?? false }
            let senders = MailSorter.senders(received)
            let heavy = Array(received.filter { $0.size >= 5_000_000 }.sorted { $0.size > $1.size }.prefix(100))
            let limit = Date().addingTimeInterval(-365 * 86_400)
            let unread = received.filter { !$0.read && $0.date < limit }.count
            // Le stesse cartelle riempite da più caselle si mostrano una volta sola.
            let all = Dictionary(grouping: jobs.flatMap(\.folders), by: \.path)
                .map { Folder(path: $0.key, isNew: $0.value.allSatisfy(\.isNew), groups: $0.value.flatMap(\.groups)) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            let ready = jobs
            await MainActor.run { [weak self] in
                guard let self, self.round == round else { return }
                self.jobs = ready
                self.movable = ready.flatMap(\.movable)
                self.movableCount = self.movable.count
                self.folders = all
                self.staying = ready.flatMap(\.staying)
                self.senders = senders
                self.heavy = heavy
                self.oldUnread = unread
            }
        }
    }

    // MARK: Scelte

    /// Tutte le mail di un mittente in una cartella ("" = restano dove sono). Vince sulle regole di Claude per lo stesso mittente.
    func assign(_ address: String, to folder: String) {
        let clean = folder.isEmpty ? "" : MailSorter.folder(folder)
        guard let clean else { notice = "Questo nome di cartella non va bene: al massimo tre livelli, per esempio «PERSONALE/Viaggi»."; return }
        notice = nil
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
        guard existingFolders.contains(from), let clean = MailSorter.folder(to) else { notice = "Questo nome di cartella non va bene, per esempio «FINANZA/Banca X»."; return }
        let target = MailSorter.reuse(clean, existing: existingFolders)
        guard !MailSorter.isLocked(target), !MailSorter.isLocked(from) else {
            notice = "Le cartelle dentro «Rate in corso» restano come le hai sistemate tu."
            return
        }
        guard target != from, !settings.merges.contains(where: { $0.da == target }), !settings.merges.contains(where: { $0.a == from }) else {
            notice = "Queste due cartelle non si possono unire così."
            return
        }
        notice = nil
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
            if settings.refile == true {
                inv.istruzioni += MailHandoff.perSender
                inv.cartelleDocumenti = MailHandoff.documentFolders()
            }
            try MailHandoff.write(inv, to: ChatHandoff.folder)
            notice = "Elenco pronto. Ora copia la frase e scrivila a Claude nella chat del progetto."
        } catch { notice = "Non riesco a scrivere l'elenco: \(error.localizedDescription)" }
    }

    func importProposal() {
        guard phase == .ready, let id = accountID else { return }
        guard let data = try? Data(contentsOf: Self.proposalURL) else {
            notice = "Non trovo ancora la proposta di Claude. Aspetta che ti dica che è pronta, poi riprova."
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
            notice = "Proposta caricata: \(p.rules.count) regole" + (p.merges.isEmpty ? "." : " e \(p.merges.count) cartelle da unire.") + (p.refused > 0 ? " \(p.refused) scartate perché il mittente o la cartella non vanno bene." : "")
        } catch { notice = (error as? MailIndex.Failure)?.text ?? error.localizedDescription }
    }

    // MARK: Riordino

    func stop() { flag.cancel() }
    /// «Riprova adesso»: si guarda subito, senza aspettare il prossimo controllo.
    func retry() { hurry = true }

    /// Il nome nell'elenco delle mail spostate: per quelle inviate conta a chi hai scritto.
    private static func shown(_ m: MailMsg) -> String? {
        m.kind == .sent ? "Inviata a \(m.to.first ?? "?")" : m.name.isEmpty ? nil : m.name
    }

    func chooseRefile(_ on: Bool) { update { $0.refile = on } }
    func chooseSent(_ on: Bool) { update { $0.withSent = on } }

    /// Il pulsante «Metti in ordine»: prima le copie doppie, poi una casella alla volta.
    func tidy() {
        guard phase == .ready, toMove + copies > 0 else { return }
        // Se l'ultima volta Mail era bloccata e si riprova, si accetta la coda che c'è: conta che non cresca.
        calm = max(20, halted ? pending ?? 0 : 0)
        halted = false; wrongDates = false
        phase = .moving
        flag.reset()
        error = nil; info = nil; missingFolders = []; outcome = nil; needsAutomation = false; needsDisk = false
        done = 0; total = toMove + copies
        activity = "Comincio…"
        let jobs = self.jobs
        Task { [weak self] in
            guard let self else { return }
            var out = Outcome(), created: [String: Set<String>] = [:]
            var ok = await self.settle(nil)
            for j in jobs where ok {
                if !j.copies.isEmpty {
                    let bin = MailSorter.reuse(MailSorter.bin, existing: j.existing)
                    ok = await self.carry(j, j.copies.map { ($0, bin) }, copies: true, created: &created, out: &out)
                }
                let moves = j.folders.flatMap { f in f.groups.flatMap { g in g.messages.map { ($0, f.path) } } }
                if ok && !moves.isEmpty { ok = await self.carry(j, moves, copies: false, created: &created, out: &out) }
            }
            out.stopped = !ok
            for id in out.runs {
                guard let r = self.runs.first(where: { $0.id == id }) else { continue }
                if r.copies == true { out.copies += r.movedCount } else {
                    out.moved += r.movedCount
                    out.folders += Set(r.moves.filter { $0.state == .moved }.map(\.to)).count
                }
                out.left += r.moves.count - r.movedCount
            }
            self.waiting = false
            self.halted = self.error != nil && !self.wrongDates
            self.activity = "Controllo che sia tutto a posto…"
            if let c = await Task.detached(operation: { try? MailIndex.read() }).value { self.show(accounts: self.accounts, content: c) }
            self.activity = ""
            self.phase = .ready
            if !out.runs.isEmpty || self.error == nil { self.outcome = out }
        }
    }

    /// Crea le cartelle che mancano e sposta. false = meglio fermarsi (il motivo è in `error`, oppure l'hai chiesto tu).
    private func carry(_ j: Job, _ chosen: [(MailMsg, String)], copies: Bool, created: inout [String: Set<String>], out: inout Outcome) async -> Bool {
        let into = j.into.id
        let create = MailSorter.toCreate(Set(chosen.map(\.1)), existing: Set(j.existing).union(created[into] ?? []))
        if !create.isEmpty {
            activity = "Creo le cartelle…"
            // Dopo una rinomina l'indice può avere ancora i nomi vecchi: con dati superati non si crea e non si sposta nulla.
            // «Da eliminare» la crea Neatnik: se Mail la conosce già va bene così.
            let check = copies ? [] : MailSorter.unexpected(create, existing: j.existing)
            switch await Task.detached(operation: { Result { try MailMover.present(check, account: into) } }).value {
            case .failure(let e): show(e); return false
            case .success(let stale) where !stale.isEmpty:
                error = "L'app Mail ha cambiato nome a qualche cartella (per esempio «\(stale[0])»), quindi mi sono fermata. Chiudi e riapri Mail, aspetta un minuto e premi «Riprova»."
                return false
            case .success: break
            }
            switch await Task.detached(operation: { Result { try MailMover.createFolders(create, account: into) } }).value {
            case .failure(let e): show(e); return false
            case .success(let missing):
                if !missing.isEmpty { missingFolders = missing; error = "Mail non mi ha lasciato creare alcune cartelle."; return false }
            }
            created[into, default: []].formUnion(create)
        }
        let moves = chosen.map { m, to in
            MailMove(id: UUID(), row: m.id, from: m.box, to: to, address: m.address, subject: m.subject, key: m.key, state: .failed, arrived: m.date, name: Self.shown(m))
        }
        let run = MailRun(id: UUID(), date: Date(), account: j.account.id, accountName: j.account.name, into: into, copies: copies ? true : nil, moves: moves)
        out.runs.append(run.id)
        return await !perform(run, careful: true)
    }

    /// Aspetta che le mail appena spostate si vedano nelle cartelle nuove e che Mail le abbia mandate al server.
    /// `run` = nil: guarda solo se Mail ha ancora del lavoro in coda.
    private func settle(_ run: UUID?) async -> Bool {
        var best = Int.max, tries = 0, still = 0
        defer { waiting = false }
        while true {
            let pause = run == nil && tries == 0 ? 0 : tries < 3 ? 3 : 15
            for _ in 0..<pause {
                if flag.isCancelled || hurry { break }
                try? await Task.sleep(nanoseconds: second)
            }
            if flag.isCancelled { return false }
            if hurry { hurry = false }
            still += pause
            tries += 1
            if let c = await Task.detached(operation: { try? MailIndex.read() }).value {
                pending = c.pending
                var missing: [MailMove] = []
                if let r = runs.firstIndex(where: { $0.id == run }) {
                    let asked = runs[r].undoable
                    missing = MailUndo.waiting(asked, in: c.messages, account: runs[r].target)
                    let lost = Set(missing.map(\.id))
                    for i in runs[r].moves.indices where runs[r].moves[i].state == .asked && !lost.contains(runs[r].moves[i].id) { runs[r].moves[i].state = .moved }
                    save(runs, Self.logURL)
                    if runs[r].target != runs[r].account, redated(runs[r], in: c.messages) { return false }
                    // Poche mail che non si ritrovano non fermano le altre: resta scritto quali sono.
                    if still > 120 && missing.count * 10 <= asked.count { missing = [] }
                }
                let queue = max(0, (c.pending ?? 0) - calm)
                if missing.isEmpty && queue == 0 { return true }
                if missing.count + queue < best { best = missing.count + queue; still = 0 }
            }
            waiting = tries >= 3
            if still >= 900 {
                error = "L'app Mail è ferma da un po' e non vado avanti finché non ha finito. Nessuna mail è stata eliminata. Chiudi e riapri Mail, poi premi «Riprova»."
                return false
            }
        }
    }

    /// Se le mail arrivano nell'altra casella con la data di oggi, si ferma tutto.
    private func redated(_ run: MailRun, in messages: [MailMsg]) -> Bool {
        let n = MailUndo.find(run.undoable, in: messages, account: run.target).found.filter { f in
            f.move.arrived.map { abs($0.timeIntervalSince(f.msg.date)) > 86_400 } ?? false
        }.count
        guard n > 0 else { return false }
        wrongDates = true
        error = "\(n) mail sono arrivate con la data di oggi, quindi mi sono fermata. Premi «Rimetti com'era» per riportarle indietro."
        if var s = all[run.account] { s.trialOK = false; s.auto = false; all[run.account] = s; save(all, Self.settingsURL); if accountID == run.account { settings = s } }
        return true
    }

    /// Sposta a piccoli gruppi. Prima di ogni gruppo il registro dice già cosa sta per succedere:
    /// anche se il Mac si spegne a metà, si può annullare. Restituisce true se si è fermato prima della fine.
    /// `careful`: ogni tanto aspetta che Mail abbia finito, le prime volte dopo poche mail.
    private func perform(_ run: MailRun, careful: Bool = false) async -> Bool {
        runs.insert(run, at: 0)
        let account = run.account, into = run.target
        var trusted = effective(account).trialOK, since = 0
        let size = careful && !trusted ? Self.firstGroup : 10
        activity = run.copies == true ? "Metto da parte le mail doppie…" : ""
        let batches = Dictionary(grouping: run.moves.indices, by: { run.moves[$0].from + "→" + run.moves[$0].to }).values
            .sorted { $0[0] < $1[0] }
            .flatMap { l in stride(from: 0, to: l.count, by: size).map { Array(l[$0..<min($0 + size, l.count)]) } }
        var troubles = 0
        for b in batches {
            if flag.isCancelled { return true }
            guard set(run.id, b, Array(repeating: (.asked, nil), count: b.count)) else {
                error = "Non riesco a scrivere il registro, quindi non sposto altro."
                return true
            }
            let part = b.map { run.moves[$0] }
            if run.copies != true { activity = "Adesso: " + part[0].to.split(separator: "/").reversed().joined(separator: ", in ") }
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
                if troubles >= 3 { error = "L'app Mail non sta spostando le mail, quindi mi sono fermata."; return true }
                since += b.count
                if careful && (since >= Self.group || !trusted) {
                    guard await settle(run.id) else { return true }
                    since = 0
                    if !trusted && troubles == 0 {
                        trusted = true
                        var s = effective(account)
                        s.trialOK = true
                        all[account] = s
                        save(all, Self.settingsURL)
                        if accountID == account { settings = s }
                    }
                }
            }
        }
        if careful && since > 0 { return await !settle(run.id) }
        return false
    }

    private func set(_ run: UUID, _ indices: [Int], _ states: [(MailMove.State, String?)]) -> Bool {
        guard let r = runs.firstIndex(where: { $0.id == run }) else { return false }
        for (i, s) in zip(indices, states) { runs[r].moves[i].state = s.0; runs[r].moves[i].note = s.1 }
        return save(runs, Self.logURL)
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

    /// La posta nuova delle caselle in vista si mette in ordine da sola.
    var autoOn: Bool { autoAccounts.contains { effective($0.id).auto } }
    private var autoAccounts: [MailAccount] { accounts.filter { a in accountID.map { $0 == a.id } ?? jobs.contains { $0.account.id == a.id } } }
    func setAuto(_ on: Bool) {
        guard !busy else { return }
        for a in autoAccounts {
            var s = effective(a.id)
            // Prima le mail di quella casella devono essere arrivate bene almeno una volta.
            s.auto = on && (s.trialOK || a.id == (s.into ?? a.id))
            if s.auto { s.trialOK = true }
            all[a.id] = s
            if accountID == a.id { settings = s }
        }
        save(all, Self.settingsURL)
        objectWillChange.send()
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
            guard case .success(let (found, content)) = result, (content.pending ?? 0) <= 20 else { self.phase = before; self.activity = ""; return }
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
    func undo(_ run: MailRun) { undo([run]) }

    /// «Rimetti com'era»: tutto l'ultimo riordino, dall'ultima cosa fatta alla prima.
    func undoOutcome() { undo((outcome?.runs ?? []).reversed().compactMap { id in runs.first { $0.id == id } }) }

    private func undo(_ list: [MailRun]) {
        let list = list.filter { !$0.undoable.isEmpty }
        guard !busy, !list.isEmpty else { return }
        phase = .undoing
        flag.reset()
        error = nil; info = nil
        outcome = nil
        done = 0; total = list.reduce(0) { $0 + $1.undoable.count }
        activity = "Cerco le mail da riportare indietro…"
        // Altrimenti al giro dopo lo smistamento automatico le sposterebbe di nuovo.
        for run in list {
            if var s = all[run.account], s.auto {
                s.auto = false
                all[run.account] = s
                if accountID == run.account { settings = s }
                save(all, Self.settingsURL)
            }
        }
        Task { [weak self] in
            guard let self else { return }
            let read = await Task.detached { Result { try MailIndex.read() } }.value
            guard case .success(let content) = read else {
                if case .failure(let e) = read { self.show(e) }
                self.phase = self.messages.isEmpty ? .idle : .ready
                return
            }
            self.activity = "Riporto le mail al loro posto…"
            var back = 0, lost = 0
            work: for run in list {
                let (found, missing) = MailUndo.find(run.undoable, in: content.messages, account: run.target, copies: run.copies == true)
                lost += missing.count
                self.total -= missing.count
                for g in Dictionary(grouping: found, by: { $0.move.to + "→" + $0.move.from }).values {
                    for start in stride(from: 0, to: g.count, by: 10) {
                        if self.flag.isCancelled { break work }
                        let part = Array(g[start..<min(start + 10, g.count)])
                        let r = await Task.detached { Result { try MailMover.move(part.map { ($0.msg.id, $0.move.address) }, account: run.target, into: run.account, from: part[0].move.to, to: part[0].move.from) } }.value
                        guard case .success(let l) = r else {
                            if case .failure(let e) = r { self.show(e) }
                            break work
                        }
                        if let i = self.runs.firstIndex(where: { $0.id == run.id }) {
                            let ok = Set(zip(part, l).filter { $0.1 == .ok }.map { $0.0.move.id })
                            for k in self.runs[i].moves.indices where ok.contains(self.runs[i].moves[k].id) { self.runs[i].moves[k].state = .restored }
                            back += ok.count
                            self.save(self.runs, Self.logURL)
                        }
                        self.done += part.count
                    }
                }
            }
            self.info = "\(back) mail riportate dove stavano" + (lost == 0 ? "." : ". \(lost) non le ho trovate nella cartella in cui le avevo messe: non le ho toccate.")
            let problem = self.error
            self.activity = "Rileggo la posta…"
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self.reload()
            if let problem { self.error = problem }
        }
    }

    /// Le schermate della prova dell'interfaccia: nessuna mail si muove.
    func pretend(moving: (done: Int, total: Int)? = nil, waiting: Bool = false, outcome: Outcome? = nil, error: String? = nil) {
        guard demo else { return }
        self.waiting = waiting
        self.outcome = outcome
        self.error = error
        if let m = moving { phase = .moving; done = m.done; total = m.total; activity = "Adesso: Amazon, in Acquisti" } else { phase = .ready }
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
