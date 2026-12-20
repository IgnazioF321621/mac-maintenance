import AppKit

/// Il dizionario del Mac (italiano e inglese): una parola che non conosce è un nome proprio (Amway, Sammito).
@MainActor
enum WordCheck {
    private static var cache: [String: Bool] = [:]
    private static let languages: [String] = {
        let all = NSSpellChecker.shared.availableLanguages
        return ["it", "en"].compactMap { l in all.first { $0 == l || $0.hasPrefix(l + "_") } }
    }()

    /// nil se sul Mac non c'è il dizionario italiano (allora non si indovinano i nomi propri).
    static var checker: ((String) -> Bool)? {
        languages.contains { $0.hasPrefix("it") } ? { isCommon($0) } : nil
    }

    static func isCommon(_ word: String) -> Bool {
        let w = word.lowercased()
        if let c = cache[w] { return c }
        var common = false
        // Solo l'italiano: in inglese «hill», «tracy», «brian» sono parole note e i cognomi diventavano minuscoli
        // («Napoleon hill»). Le parole che l'italiano non conosce tengono l'iniziale maiuscola.
        for lang in languages where lang.hasPrefix("it") {
            let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: lang, wrap: false,
                                                        inSpellDocumentWithTag: 0, wordCount: nil)
            if r.location == NSNotFound { common = true; break }
        }
        cache[w] = common
        return common
    }
}
