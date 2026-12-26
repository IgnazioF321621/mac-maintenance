import Foundation

/// Le scelte di chi usa l'app: stile dei nomi, cartelle di partenza, se si fa aiutare da Claude.
/// Si legge anche dai lavori in secondo piano, per questo è protetto da un lock.
final class NamingPrefs: @unchecked Sendable {
    static let shared = NamingPrefs()

    static let claudeKey = "neatnik.claude"
    private static let sectionsKey = "neatnik.sezioni"
    private static let styleKey = "neatnik.stile", planKey = "neatnik.cartelle"
    private static let doneKey = "neatnik.impostato", newKey = "neatnik.nuovo"

    private let defaults: UserDefaults
    private let file: URL
    private let lock = NSLock()
    private var _style: NameStyle
    private var _sections: [String: SectionNames]
    private var _plan: FolderPlan?
    private var _claude: Bool
    private var _learned: Learned
    private var _enti: EnteList

    init(defaults: UserDefaults = .standard, file: URL = NamingPrefs.learnedURL) {
        self.defaults = defaults
        self.file = file
        func read<T: Decodable>(_ key: String, _ t: T.Type) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(t, from: $0) }
        }
        let s = read(Self.styleKey, NameStyle.self)
        _style = s?.isValid == true ? s! : .enteFirst
        _sections = (read(Self.sectionsKey, [String: SectionNames].self) ?? [:]).filter { $0.value.file.isValid }
        _plan = read(Self.planKey, FolderPlan.self)
        _claude = defaults.object(forKey: Self.claudeKey) as? Bool ?? true
        _learned = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Learned.self, from: $0) } ?? Learned()
        _enti = EnteList(learned: _learned.enti)
    }

    private func sync<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    /// Lo stile di partenza, per le sezioni che non hanno ancora il loro.
    var style: NameStyle { sync { _style } }

    // MARK: Formato di ogni sezione

    /// Senza una scelta: Rinomina e Organizza usano lo stile di partenza, Converti e Comprimi tengono il nome originale.
    func names(_ s: NamingSection) -> SectionNames {
        sync { _sections[s.rawValue] ?? SectionNames(file: _style, originale: !s.hasFolders) }
    }
    /// La domanda della prima volta ha già avuto risposta.
    func asked(_ s: NamingSection) -> Bool { sync { _sections[s.rawValue] != nil } }

    func save(_ n: SectionNames, for s: NamingSection) {
        let all = sync { () -> [String: SectionNames] in _sections[s.rawValue] = n; return _sections }
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.sectionsKey)
    }

    // MARK: Cartelle e aiuto di Claude

    /// nil = le regole di sempre (quelle di Ignazio).
    var plan: FolderPlan? { sync { _plan } }
    var usesClaude: Bool { sync { _claude } }
    var enti: EnteList { sync { _enti } }

    func save(style: NameStyle, plan: FolderPlan?, usesClaude: Bool) {
        sync { _style = style; _plan = plan; _claude = usesClaude }
        defaults.set(try? JSONEncoder().encode(style), forKey: Self.styleKey)
        if let plan { defaults.set(try? JSONEncoder().encode(plan), forKey: Self.planKey) } else { defaults.removeObject(forKey: Self.planKey) }
        defaults.set(usesClaude, forKey: Self.claudeKey)
        defaults.set(true, forKey: Self.doneKey)
    }

    // MARK: Primo avvio

    /// Da chiamare all'avvio, prima di tutto il resto. true = l'app è nuova su questo Mac: si chiede come si vogliono i nomi.
    /// Chi la usava già non vede nessuna domanda e tiene il suo stile e i passaggi con Claude.
    func needsSetup(alreadyUsed: Bool = NamingPrefs.usedBefore) -> Bool {
        if defaults.bool(forKey: Self.doneKey) { return false }
        // Segnato subito: se la finestra viene chiusa a metà, la volta dopo l'app deve ricordarsi che era nuova.
        if !defaults.bool(forKey: Self.newKey) {
            if alreadyUsed { defaults.set(true, forKey: Self.doneKey); return false }
            defaults.set(true, forKey: Self.newKey)
        }
        sync { _claude = false }
        defaults.set(false, forKey: Self.claudeKey)
        return true
    }

    private static let supportDir = Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac", isDirectory: true)
    static let learnedURL = supportDir.appendingPathComponent("nomi-imparati.json")

    /// Tracce delle versioni precedenti: registro, scambio con Claude o preferenze di Organizza.
    static var usedBefore: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: supportDir.path)
            || fm.fileExists(atPath: Safety.home.appendingPathComponent("PuliziaMac").path)
            || ["organizza.rinomina", "organizza.giorniRecenti", "organizza.sottocartelle", "organizza.scheda"]
                .contains { UserDefaults.standard.object(forKey: $0) != nil }
    }

    // MARK: Correzioni ricordate

    struct Fix: Codable, Equatable { var descrizione: String; var ente: String }
    struct Learned: Codable { var enti: [String] = []; var correzioni: [String: Fix] = [:] }

    /// Quante correzioni ricorda l'app.
    var learnedCount: Int { sync { _learned.correzioni.count + _learned.enti.count } }

    /// Parole che da sole non dicono di quale documento si tratta: correggere «Fattura» in «Fattura idraulico»
    /// non deve valere per tutte le fatture.
    private static let bareTypes: Set<String> = ["fattura", "ricevuta", "bolletta", "contratto", "referto", "preventivo", "certificato",
                                                "biglietto", "prenotazione", "polizza", "pagamento", "bonifico", "nota", "lettera", "modulo"]

    /// Le parole del nome automatico, senza numeri. nil = troppo generico per ricordarlo.
    static func fixKey(desc: String, ente: String) -> String? {
        let words = OrgRules.fold(desc).split { !$0.isLetter }.map(String.init)
        let k = words.joined(separator: " ")
        guard k.filter({ $0.isLetter }).count >= 4, !LocalNaming.isGeneric(desc) else { return nil }
        if ente.isEmpty && bareTypes.contains(k) { return nil }
        return k + "|" + OrgRules.fold(ente)
    }

    func fix(desc: String, ente: String) -> Fix? {
        guard let k = Self.fixKey(desc: desc, ente: ente) else { return nil }
        return sync { _learned.correzioni[k] }
    }

    struct Lesson { var localDesc: String; var localEnte: String; var desc: String; var ente: String; var corrected: Bool }

    /// Dopo una rinomina riuscita: gli enti nuovi si ricordano sempre (servono a rileggere i nomi senza parentesi),
    /// le correzioni solo quelle scritte a mano.
    func learn(_ lessons: [Lesson]) {
        guard !usesClaude || NamingSection.allCases.contains(where: { !names($0).file.isOriginal }) else { return }
        lock.lock()
        for l in lessons {
            let ente = Renamer.clean(l.ente), desc = Renamer.clean(l.desc)
            if ente.count >= 3, ente.contains(where: { $0.isLetter }), !_enti.isEnte(ente), !_learned.enti.contains(ente) { _learned.enti.append(ente) }
            guard l.corrected, !desc.isEmpty else { continue }
            let f = Fix(descrizione: desc, ente: ente)
            // Anche il nome corretto vale come partenza: rileggendo il file, la proposta resta quella scritta a mano.
            for k in [Self.fixKey(desc: l.localDesc, ente: l.localEnte), Self.fixKey(desc: desc, ente: ente),
                      Self.fixKey(desc: desc, ente: l.localEnte)] {
                if let k { _learned.correzioni[k] = f }
            }
        }
        _enti = EnteList(learned: _learned.enti)
        let copy = _learned
        lock.unlock()
        store(copy)
    }

    func forget() {
        sync { _learned = Learned(); _enti = EnteList(learned: []) }
        store(Learned())
    }

    private func store(_ l: Learned) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(l).write(to: file, options: .atomic)
    }

    /// Un ente scritto da te, cercato ovunque nel nome di un file (parola intera).
    func learnedEnte(in name: String) -> String? {
        let enti = sync { _learned.enti }
        guard !enti.isEmpty else { return nil }
        let t = " " + OrgRules.fold(name).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        return enti.sorted { $0.count > $1.count }.first {
            let k = OrgRules.fold($0).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return !k.isEmpty && t.contains(" " + k + " ")
        }
    }
}
