import Foundation

/// Chiamata diretta all'API di Claude (Messages API via HTTP: per Swift non
/// esiste un SDK ufficiale). Manda solo nome, tipo, data e — se scelto —
/// un breve estratto di ogni file. Mai il file intero.
struct ClaudeClient {
    static let model = "claude-opus-5-5"
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    // Prezzi di Claude Opus 5.5 (dollari per milione di token).
    static let inputPrice = 4.0
    static let outputPrice = 20.0
    static let batchSize = 80

    let apiKey: String

    struct Usage { var input = 0; var output = 0
        var cost: Double { Double(input) / 1e6 * ClaudeClient.inputPrice + Double(output) / 1e6 * ClaudeClient.outputPrice }
    }

    enum ClaudeError: LocalizedError {
        case http(Int, String), refusal, badResponse(String)
        var errorDescription: String? {
            switch self {
            case .http(401, _): return "La chiave API non è valida. Controlla di averla copiata per intero."
            case .http(402, _), .http(403, _): return "L'account Claude non ha credito o non è autorizzato. Controlla la fatturazione nella console."
            case .http(429, _): return "Troppe richieste in poco tempo. Riprova tra un minuto."
            case .http(let c, let m): return "Errore dal servizio Claude (\(c)): \(m)"
            case .refusal: return "Claude ha rifiutato di rispondere per questi file."
            case .badResponse(let m): return "Risposta non comprensibile: \(m)"
            }
        }
    }

    static let systemPrompt = """
    Aiuti una persona a riordinare i file del suo Mac in cartelle per argomento.
    Per ogni file proponi due livelli: un macro-argomento (per esempio Lavoro, Casa, Finanze, Salute, Viaggi, \
    Personale, Studio, Hobby, Amministrazione) e un mini-argomento più specifico (per esempio un cliente, un \
    progetto, un fornitore, un viaggio, un anno). Usa nomi brevi in italiano, al massimo 3 parole, senza / e :.
    Tieni la struttura semplice: in tutto al massimo 10 macro-argomenti, e riusa quelli già esistenti quando \
    hanno senso, scritti esattamente allo stesso modo. Raggruppa i file simili sotto lo stesso mini-argomento.
    Se dal nome e dall'estratto non si capisce l'argomento, usa macro «Da smistare» e mini «Vari».
    Rispondi con un'assegnazione per ogni id ricevuto.
    """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "assignments": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "integer"],
                        "macro": ["type": "string"],
                        "mini": ["type": "string"],
                    ],
                    "required": ["id", "macro", "mini"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["assignments"],
        "additionalProperties": false,
    ]

    static func describe(_ f: OrgFile, withExcerpt: Bool) -> String {
        var line = "id=\(f.id) | nome: \(f.display) | tipo: \(f.kind)"
        if let m = f.modified { line += " | modificato: \(m.formatted(.iso8601.year().month()))" }
        if withExcerpt, !f.excerpt.isEmpty { line += " | estratto: \(f.excerpt)" }
        return line
    }

    static func userPrompt(folder: String, files: [OrgFile], existing: [String: Set<String>], withExcerpt: Bool) -> String {
        var s = "Cartella da riordinare: \(folder)\n"
        if !existing.isEmpty {
            s += "Argomenti già usati (riusali se adatti):\n"
            for (macro, minis) in existing.sorted(by: { $0.key < $1.key }) {
                s += "- \(macro): \(minis.sorted().joined(separator: ", "))\n"
            }
        }
        s += "File:\n" + files.map { describe($0, withExcerpt: withExcerpt) }.joined(separator: "\n")
        return s
    }

    /// Stima prudente del costo (in dollari) prima di partire.
    static func estimateCost(files: [OrgFile], withExcerpt: Bool) -> Double {
        let chars = files.reduce(0) { $0 + describe($1, withExcerpt: withExcerpt).count + 1 }
        let batches = max(1, Int((Double(files.count) / Double(batchSize)).rounded(.up)))
        let input = Double(chars) / 3.0 + Double(batches) * 900
        let output = Double(files.count) * 30 * 2.5 + Double(batches) * 500   // risposta + ragionamento
        return input / 1e6 * inputPrice + output / 1e6 * outputPrice
    }

    static func body(prompt: String, withFallbacks: Bool) -> [String: Any] {
        var b: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
            "messages": [["role": "user", "content": prompt]],
        ]
        if withFallbacks { b["fallbacks"] = "default" }
        return b
    }

    /// Una richiesta per un gruppo di file. Restituisce id → (macro, mini).
    func categorize(folder: String, files: [OrgFile], existing: [String: Set<String>],
                    withExcerpt: Bool) async throws -> ([Int: (String, String)], Usage) {
        let prompt = Self.userPrompt(folder: folder, files: files, existing: existing, withExcerpt: withExcerpt)
        do {
            return try await send(prompt, withFallbacks: true)
        } catch ClaudeError.http(400, let msg) where msg.lowercased().contains("fallback") {
            return try await send(prompt, withFallbacks: false)
        }
    }

    private func send(_ prompt: String, withFallbacks: Bool) async throws -> ([Int: (String, String)], Usage) {
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if withFallbacks { req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        req.httpBody = try JSONSerialization.data(withJSONObject: Self.body(prompt: prompt, withFallbacks: withFallbacks))

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let msg = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw ClaudeError.http(status, msg)
        }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> ([Int: (String, String)], Usage) {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeError.badResponse("non è JSON")
        }
        if (obj["stop_reason"] as? String) == "refusal" { throw ClaudeError.refusal }
        var usage = Usage()
        if let u = obj["usage"] as? [String: Any] {
            usage.input = (u["input_tokens"] as? Int ?? 0) + (u["cache_read_input_tokens"] as? Int ?? 0)
                + (u["cache_creation_input_tokens"] as? Int ?? 0)
            usage.output = u["output_tokens"] as? Int ?? 0
        }
        let blocks = obj["content"] as? [[String: Any]] ?? []
        guard let text = blocks.last(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let list = json["assignments"] as? [[String: Any]] else {
            throw ClaudeError.badResponse("manca l'elenco delle assegnazioni")
        }
        var out: [Int: (String, String)] = [:]
        for a in list {
            guard let id = a["id"] as? Int else { continue }
            let macro = Organizer.cleanTopic(a["macro"] as? String ?? "", fallback: "Da smistare")
            let mini = Organizer.cleanTopic(a["mini"] as? String ?? "", fallback: "Vari")
            out[id] = (macro, mini)
        }
        return (out, usage)
    }
}
