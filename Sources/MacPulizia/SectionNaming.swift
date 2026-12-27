import Foundation

/// Le sezioni che danno un nome a file o cartelle: ognuna chiede il suo formato la prima volta che si apre, poi lo ricorda.
enum NamingSection: String, CaseIterable, Identifiable {
    case rename, organize, convert, compress
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rename: return "Rinomina"
        case .organize: return "Organizza"
        case .convert: return "Converti"
        case .compress: return "Comprimi"
        }
    }
    /// Dà un nome anche alle cartelle.
    var hasFolders: Bool { self == .rename || self == .organize }
    /// Si può lasciare ai file il nome che hanno.
    var canKeepNames: Bool { self != .rename }
}

/// Come si scrivono i nomi delle cartelle.
enum FolderStyle: String, Codable, CaseIterable, Identifiable {
    case iniziale, parole, maiuscolo, invariato
    var id: String { rawValue }
    var label: String {
        switch self {
        case .iniziale: return "Solo l'iniziale maiuscola"
        case .parole: return "Ogni parola maiuscola"
        case .maiuscolo: return "Tutto maiuscolo"
        case .invariato: return "Come sono"
        }
    }
    var example: String {
        switch self {
        case .iniziale: return "Bollette di casa"
        case .parole: return "Bollette di Casa"
        case .maiuscolo: return "BOLLETTE DI CASA"
        case .invariato: return "nessun cambio di maiuscole"
        }
    }

    /// Il nome scritto in questo modo. Le cartelle numerate («3. BUSINESS») e i marchi (eSpring) restano come sono.
    func apply(_ name: String, keep: Set<String> = [], isCommon: ((String) -> Bool)? = nil) -> String {
        switch self {
        case .invariato: return name
        case .iniziale: return Organizer.sentenceCase(name, keep: keep, isCommon: isCommon)
        case .parole, .maiuscolo:
            let t = name.trimmingCharacters(in: .whitespaces)
            if t.range(of: #"^\d+[.)]?\s"#, options: .regularExpression) != nil { return name }
            var first = true
            return t.components(separatedBy: " ").map { w -> String in
                let letters = w.filter { $0.isLetter }
                guard !letters.isEmpty else { return w }
                defer { first = false }
                if zip(letters, letters.dropFirst()).contains(where: { $0.0.isLowercase && $0.1.isUppercase }) { return w }
                if self == .maiuscolo { return w.uppercased() }
                if !first && Organizer.smallWords.contains(letters.lowercased()) { return w.lowercased() }
                let allUpper = letters.allSatisfy { $0.isUppercase }
                if allUpper && !Organizer.smallWords.contains(letters.lowercased())
                    && (letters.count <= 3 || Organizer.knownAcronyms.contains(letters)) { return w }
                let low = w.lowercased()
                guard let i = low.firstIndex(where: { $0.isLetter }) else { return w }
                return String(low[..<i]) + low[i].uppercased() + String(low[low.index(after: i)...])
            }.joined(separator: " ")
        }
    }

    /// Da aggiungere alle istruzioni per Claude, che descrivono il formato di partenza.
    var chatNote: String {
        self == .iniziale ? "" : "\nATTENZIONE, maiuscole nei nomi di cartella: qui vale «\(label)» (es. «\(example)»), non solo l'iniziale maiuscola."
    }
}

/// Il formato scelto in una sezione.
struct SectionNames: Codable, Equatable {
    var file: NameStyle
    var cartelle: FolderStyle = .iniziale
    /// Converti e Comprimi: il file nuovo tiene il nome dell'originale.
    var originale = false
}

extension NameStyle {
    /// Lo stile scelto in quella sezione.
    static func of(_ s: NamingSection) -> NameStyle { NamingPrefs.shared.names(s).file }
}

/// I nomi dei file che nascono in Converti e Comprimi, quando non si tiene quello originale.
/// Si usa dal thread principale; solo la lettura dei file va in secondo piano.
final class OutputNames: @unchecked Sendable {
    /// Un originale e l'estensione del file che ne nasce.
    struct Source { let url: URL; let ext: String }

    let section: NamingSection
    /// Il nome nuovo, senza estensione. Se un file non c'è, tiene il suo.
    private(set) var names: [URL: String] = [:]
    private(set) var preparing = false
    /// Chiamata prima di ogni cambiamento, per ridisegnare la sezione.
    var willChange: () -> Void = {}

    private var chosen: [Source] = []
    private var parts: [URL: RenParts] = [:]
    private var seen = Set<URL>()
    /// Cambia a ogni richiesta: una lettura superata non decide più i nomi.
    private var turn = 0
    /// Cambia con il formato: le letture fatte con quello vecchio si buttano.
    private var generation = 0

    init(section: NamingSection) { self.section = section }

    /// I file scelti in questo momento.
    func choose(_ list: [Source]) {
        chosen = list
        turn += 1
        let set = NamingPrefs.shared.names(section)
        if set.originale || list.isEmpty {
            if preparing || !names.isEmpty { willChange(); names = [:]; preparing = false }
            return
        }
        let missing = list.filter { !seen.contains($0.url) }
        guard !missing.isEmpty else {
            willChange()
            names = Self.assign(list, parts: parts, style: set.file)
            preparing = false
            return
        }
        willChange()
        preparing = true
        let mine = turn, gen = generation
        Task.detached(priority: .userInitiated) {
            let read = Self.read(missing, style: set.file)
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.parts.merge(read) { $1 }
                self.seen.formUnion(missing.map(\.url))
                guard self.turn == mine else { return }
                self.willChange()
                self.names = Self.assign(self.chosen, parts: self.parts, style: set.file)
                self.preparing = false
            }
        }
    }

    /// Il formato è cambiato.
    func refresh() {
        generation += 1
        parts = [:]
        seen = []
        choose(chosen)
    }

    /// Una ricerca nuova: i file possono essere cambiati.
    func clear() {
        chosen = []
        refresh()
    }

    /// Legge i file (nome, dati della foto o del PDF, testo) e ne ricava i pezzi del nome.
    static func read(_ list: [Source], style: NameStyle) -> [URL: RenParts] {
        LocalNaming.warm(list.map { ($0.url, LocalNaming.fileExt($0.url)) }, style: style) { _, _ in }
        var out: [URL: RenParts] = [:]
        for s in list {
            let modified = (try? s.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            out[s.url] = Renamer.localParts(for: s.url, modified: modified, style: style, finalExt: s.ext)
        }
        return out
    }

    /// I nomi senza estensione, numerati come in Rinomina quando sono uguali.
    static func assign(_ list: [Source], parts: [URL: RenParts], style: NameStyle) -> [URL: String] {
        var from: [URL] = [], files: [RenFile] = []
        for s in list {
            guard let p = parts[s.url] else { continue }
            // Come se l'originale avesse già l'estensione finale: così si confronta con i file già presenti.
            let url = s.url.deletingLastPathComponent().appendingPathComponent(Renamer.stem(s.url) + "." + p.ext)
            var f = RenFile(id: from.count, url: url, rel: "", size: 0, kind: "", date: p.date, dateSource: "",
                            desc: p.desc, ente: p.ente, dopo: p.dopo)
            f.precisione = p.precisione
            files.append(f)
            from.append(s.url)
        }
        Renamer.assignNames(&files, style: style)
        var out: [URL: String] = [:]
        for f in files where !f.newName.isEmpty { out[from[f.id]] = (f.newName as NSString).deletingPathExtension }
        return out
    }
}
