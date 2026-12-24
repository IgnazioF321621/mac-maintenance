import Foundation

/// Le cartelle di partenza di chi non ha già un suo archivio: pochi argomenti, con i nomi che preferisce.
/// Senza un piano (Ignazio) valgono le regole di `Organizer.keywordRules`, come sempre.
struct FolderPlan: Codable, Equatable {
    enum Topic: String, Codable, CaseIterable, Identifiable {
        case casa, lavoro, salute, soldi, viaggi, foto, altro
        var id: String { rawValue }
        var defaultName: String {
            switch self {
            case .casa: return "Casa"
            case .lavoro: return "Scuola e lavoro"
            case .salute: return "Salute"
            case .soldi: return "Soldi"
            case .viaggi: return "Viaggi"
            case .foto: return "Foto e video"
            case .altro: return "Altro"
            }
        }
        var icon: String {
            switch self {
            case .casa: return "house"
            case .lavoro: return "graduationcap"
            case .salute: return "cross.case"
            case .soldi: return "eurosign.circle"
            case .viaggi: return "airplane"
            case .foto: return "photo"
            case .altro: return "tray"
            }
        }
        var hint: String {
            switch self {
            case .casa: return "bollette, affitto, contratti"
            case .lavoro: return "compiti, tesi, curriculum, buste paga"
            case .salute: return "referti, ricette, visite"
            case .soldi: return "banca, fatture, ricevute, tasse"
            case .viaggi: return "biglietti e prenotazioni"
            case .foto: return "immagini, video e schermate"
            case .altro: return "tutto quello che non rientra nelle altre"
            }
        }
        /// Nomi con cui una cartella così potrebbe già esistere.
        var synonyms: [String] {
            switch self {
            case .casa: return ["casa", "abitazione", "appartamento", "home"]
            case .lavoro: return ["scuola e lavoro", "scuola", "lavoro", "universita", "studio", "work"]
            case .salute: return ["salute", "medico", "sanita", "cartella medica", "health"]
            case .soldi: return ["soldi", "finanze", "banca", "finanza", "amministrazione", "spese"]
            case .viaggi: return ["viaggi", "vacanze", "travel"]
            case .foto: return ["foto e video", "foto", "immagini", "photos"]
            case .altro: return ["altro", "varie", "vari"]
            }
        }
    }

    /// Solo i nomi diversi da quelli del modello.
    var nomi: [String: String] = [:]
    /// Argomenti tolti: i loro file vanno in «Altro».
    var spenti: Set<String> = []

    func isOn(_ t: Topic) -> Bool { t == .altro || !spenti.contains(t.rawValue) }

    func name(_ t: Topic) -> String {
        Organizer.cleanTopic(nomi[t.rawValue] ?? "", fallback: t.defaultName)
    }

    var folderNames: [String] { Topic.allCases.filter(isOn).map(name) }

    /// Le cartelle scelte tengono il nome scritto dalla persona, maiuscole comprese.
    func owns(_ macro: String) -> Bool { folderNames.contains { OrgRules.fold($0) == OrgRules.fold(macro) } }

    /// Abbina gli argomenti alle cartelle che ci sono già, quando il nome è chiaro.
    mutating func match(existing: [String]) {
        for t in Topic.allCases {
            for s in t.synonyms {
                // «3. Casa» e «Casa» sono la stessa cosa.
                if let f = existing.first(where: { OrgRules.fold($0).drop { $0.isNumber || $0 == "." || $0 == " " } == s }) {
                    nomi[t.rawValue] = f
                    break
                }
            }
        }
    }

    // MARK: Dove va un file

    /// Inizio delle parole → argomento e sottocartella. Vince la prima regola; quelle in `exact` devono combaciare per intero.
    private static let words: [(stems: [String], exact: [String], topic: Topic, mini: String)] = [
        (["bollett", "utenz"], ["enel", "a2a", "hera", "iren", "sorgenia", "acea"], .casa, "Bollette"),
        (["affitt", "locazion", "condomin"], ["imu", "tari"], .casa, "Casa e affitto"),
        (["refert", "medic", "vaccin", "radiograf", "ecograf"], ["ricetta", "analisi", "visita"], .salute, "Documenti medici"),
        (["cedolin", "stipend"], ["paga"], .lavoro, "Buste paga"),
        (["curricul"], ["cv", "resume"], .lavoro, "Curriculum"),
        (["compit", "universit", "lezion", "appunt", "pagell", "scuol", "scolast", "dispens"], ["tesi", "tesina", "esame", "esami"], .lavoro, "Studio"),
        (["boarding", "prenotazion", "booking", "itinerar", "imbarc"], ["biglietto", "biglietti", "ticket", "volo", "hotel"], .viaggi, "Biglietti e prenotazioni"),
        (["dichiarazion", "tass"], ["730", "cud", "f24", "isee"], .soldi, "Tasse"),
        (["bonific", "estratt", "statement"], ["banca", "bank"], .soldi, "Banca"),
        (["fattur", "invoice"], [], .soldi, "Fatture"),
        (["ricevut", "receipt", "scontrin", "preventiv"], [], .soldi, "Ricevute e preventivi"),
        (["contratt", "contract", "polizz", "assicuraz"], [], .casa, "Contratti e assicurazioni"),
        (["screenshot", "istantane", "schermat"], [], .foto, "Schermate"),
    ]

    func place(name: String, kind: String, modified: Date?) -> (macro: String, mini: String) {
        let tokens = OrgRules.fold(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for r in Self.words where tokens.contains(where: { t in r.exact.contains(t) || r.stems.contains { t.hasPrefix($0) } }) {
            return place(r.topic, r.mini)
        }
        if ["Immagini", "Video"].contains(kind) {
            return place(.foto, modified.map { String(Calendar.current.component(.year, from: $0)) } ?? "Senza data")
        }
        return place(.altro, kind)
    }

    func place(_ t: Topic, _ mini: String) -> (macro: String, mini: String) {
        isOn(t) ? (name(t), mini) : (name(.altro), mini)
    }
}
