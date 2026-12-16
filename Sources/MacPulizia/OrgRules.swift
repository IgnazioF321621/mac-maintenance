import Foundation

/// Una regola personale (idea presa da Hazel): «se il nome contiene … allora va in … ».
/// Le regole valgono quando la destinazione è l'archivio Documenti, e vincono sulla proposta locale e su Claude.
/// Un file spostato a mano nell'anteprima non viene più toccato dalle regole.
struct OrgRule: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Parole da cercare nel nome del file, separate da virgola: basta che ce ne sia una (es. «Enegan, enegan luce»).
    var contiene: String
    /// Tipo di file (es. «Documenti», «Immagini»); vuoto = qualsiasi.
    var tipo: String = ""
    var macro: String
    var mini: String
    /// Facoltativi, per Riordino + Rinomina: ente e descrizione del nome nuovo.
    var ente: String = ""
    var descrizione: String = ""
    var attiva = true

    var terms: [String] {
        contiene.split(separator: ",").map { OrgRules.fold(String($0)) }.filter { !$0.isEmpty }
    }

    /// Testo breve della regola, es. «Enegan → 7. PERSONALE › Bollette casa».
    var summary: String {
        let dest = mini.isEmpty ? macro : "\(macro) › \(mini)"
        var t = "«\(contiene)»" + (tipo.isEmpty ? "" : " (\(tipo.lowercased()))") + " → " + dest
        if !ente.isEmpty || !descrizione.isEmpty {
            t += " · nome «" + (ente.isEmpty ? "" : "[\(ente)] ") + (descrizione.isEmpty ? "…" : descrizione) + "»"
        }
        return t
    }

    func matches(_ f: OrgFile) -> Bool {
        guard attiva, !terms.isEmpty else { return false }
        if !tipo.isEmpty && f.kind != tipo { return false }
        let name = OrgRules.fold(f.name)
        return terms.contains { name.contains($0) }
    }
}

enum OrgRules {
    static var fileURL: URL {
        Safety.home.appendingPathComponent("Library/Application Support/Pulizia Mac/regole-organizza.json")
    }

    /// Minuscolo, senza accenti, in Unicode NFC: «Bollétta» e «bolletta» combaciano.
    static func fold(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "it_IT"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func load() -> [OrgRule] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([OrgRule].self, from: data)) ?? []
    }

    static func save(_ rules: [OrgRule]) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let data = try? enc.encode(rules) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// La prima regola (in ordine) che vale per il file.
    static func first(for f: OrgFile, in rules: [OrgRule]) -> OrgRule? {
        rules.first { $0.matches(f) }
    }

    /// Una parola utile del nome per proporre una regola: l'ente tra parentesi, un ente noto, o la prima parola lunga.
    static func suggestedTerm(for f: OrgFile) -> String {
        if let e = f.ren?.ente, !e.isEmpty { return e }
        let stem = (f.name as NSString).deletingPathExtension
        if let r = stem.range(of: #"^\s*\[([^\]]+)\]"#, options: .regularExpression) {
            return String(stem[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        }
        if let e = Renamer.findEnte(in: stem) { return e }
        let words = stem.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 }
        return words.first ?? stem
    }
}
