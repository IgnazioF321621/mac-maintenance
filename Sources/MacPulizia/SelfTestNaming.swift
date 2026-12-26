import Foundation

/// Prove dello stile dei nomi, delle cartelle di partenza e dei nomi senza Claude (solo logica, nessun file toccato).
extension SelfTest {
    static func namingTest() {
        func fail(_ s: String) -> Never { print("ERRORE stile dei nomi: \(s)"); exit(1) }
        func expect(_ got: String, _ want: String, _ what: String) { if got != want { fail("\(what): «\(got)», atteso «\(want)»") } }
        let prefs = NamingPrefs.shared
        defer { prefs.forget(); prefs.save(style: .enteFirst, plan: nil, usesClaude: true) }
        sectionTest()

        // Gli esempi mostrati nella scelta.
        for (s, want) in [(NameStyle.enteFirst, "[Enel] 2026-03 Bolletta luce.pdf"), (.dataPrima, "2026-03 Enel Bolletta luce.pdf"),
                          (.descrizionePrima, "Bolletta luce Enel 2026-03.pdf"), (.semplice, "Bolletta luce Enel.pdf")] {
            expect(s.example, want, "esempio")
        }

        /// Il nome che l'app proporrebbe per un file con questo nome (senza guardare dentro).
        func rename(_ stem: String, _ style: NameStyle, ext: String = "pdf") -> String {
            var s = stem, ente: String?
            if let r = s.range(of: #"^\s*\[[^\]]+\]\s*"#, options: .regularExpression) {
                ente = Renamer.clean(String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[] ")))
                s = String(s[r.upperBound...])
            }
            let sp = style.split(stem: s, ext: ext)
            let p = sp.map { (date: $0.date, rest: $0.rest, after: $0.after) } ?? Renamer.parse(stem: s)
            var desc = Renamer.describe(p.rest, ext: ext)
            let e = ente ?? sp?.ente ?? prefs.learnedEnte(in: s) ?? Renamer.findEnte(in: s)
            if let e { desc = Renamer.removeEnte(e, from: desc, ext: ext) }
            let name = style.compose(RenParts(desc: desc, ente: e ?? "", date: p.date, dopo: Renamer.clean(p.after), ext: "", precisione: sp?.precisione))
            return name
        }

        // Ogni combinazione: un nome già sistemato non cambia più, anche con il numero dei nomi uguali e la coda.
        var styles: [NameStyle] = []
        for o in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            for b in [true, false] {
                for f in NameStyle.DateFormat.allCases {
                    for w in NameStyle.DateWhen.allCases {
                        styles.append(NameStyle(ordine: o.map { NameStyle.Piece.allCases[$0] }, parentesi: b, formatoData: f, quandoData: w))
                    }
                }
            }
        }
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 15))
        let samples = [("Bolletta luce", "Enel", ""), ("Bolletta luce", "Enel", "2"), ("Contratto affitto", "", ""), ("Contratto affitto", "", "1"),
                       ("Reso", "Apple", ""), ("Dichiarazione", "Agenzia delle Entrate", "3"), ("Documento", "TIM", "")]
        for s in styles where !s.isOriginal {
            prefs.save(style: s, plan: nil, usesClaude: true)
            for (d, e, n) in samples {
                let name = s.compose(RenParts(desc: d, ente: e, date: day, dopo: n, ext: ""))
                // Con «mai» la data non c'è proprio: non deve tornare.
                expect(rename(name, s), name, "\(s.pattern) (\(s.formatoData.rawValue), \(s.quandoData.rawValue)) riletto")
            }
        }

        // Dallo stile di Ignazio agli altri.
        prefs.save(style: .descrizionePrima, plan: nil, usesClaude: true)
        expect(rename("[Enel] 2026-03 Bolletta luce", .descrizionePrima), "Bolletta luce Enel 2026-03", "conversione")
        expect(rename("[Enel] Bolletta luce 2026-03 saldo", .descrizionePrima), "Bolletta luce Enel 2026-03 saldo", "conversione con coda")
        expect(rename("2026-03 Enel Bolletta luce", .descrizionePrima), "Bolletta luce Enel 2026-03", "da data davanti")
        expect(rename("Istantanea 2024-03-15 alle 10.32.15", .descrizionePrima), "Schermata 2024-03", "schermata")
        expect(rename("fattura_enel 15.03.24", .dataPrima), "2024-03 Enel Fattura", "nome nuovo")
        expect(rename("Calendario 2025", .dataPrima), "2025 Calendario", "solo anno")
        expect(rename("Calendario 2025", .semplice), "Calendario 2025", "anno tenuto senza data")
        let days = NameStyle(ordine: [.data, .ente, .descrizione], parentesi: false, formatoData: .giorno)
        expect(rename("2026-03 Enel Bolletta luce", days), "2026-03 Enel Bolletta luce", "giorno non inventato")
        expect(rename("Partita [1920x1080] 2026-03", NameStyle(ordine: [.descrizione, .ente, .data])), "Partita (1920x1080) 2026-03", "parentesi che non sono un ente")

        // Correzioni ricordate: valgono per i nomi simili, mai per quelli generici.
        prefs.forget()
        prefs.save(style: .dataPrima, plan: nil, usesClaude: false)
        prefs.learn([.init(localDesc: "Scan caldaia 03", localEnte: "", desc: "Manutenzione caldaia", ente: "Rossi Impianti", corrected: true),
                     .init(localDesc: "Documento 12", localEnte: "", desc: "Tema di storia", ente: "", corrected: true),
                     .init(localDesc: "Fattura 118", localEnte: "", desc: "Fattura idraulico", ente: "Verdi", corrected: true)])
        if prefs.fix(desc: "Scan caldaia 07", ente: "")?.descrizione != "Manutenzione caldaia" { fail("correzione non ricordata") }
        if prefs.fix(desc: "Documento 15", ente: "") != nil || prefs.fix(desc: "Fattura 119", ente: "") != nil { fail("correzione troppo generica") }
        expect(rename("2026-03 Rossi Impianti Manutenzione caldaia", .descrizionePrima), "Manutenzione caldaia Rossi Impianti 2026-03", "ente imparato")

        // Documenti riconosciuti dal testo.
        func part(_ desc: String) -> RenParts { RenParts(desc: desc, ente: "", date: day, dopo: "", ext: "pdf") }
        let bill = "Enel Energia Bolletta per la fornitura di energia elettrica Data di emissione: 08/02/2025 Consumo 210 kWh Fattura n. 44"
        let r = LocalNaming.improve(part("Documento 0003"), date: .file, text: bill)
        expect(prefs.style.compose(r.parts), "2025-02 Enel Bolletta luce.pdf", "bolletta senza nome")
        let kept = LocalNaming.improve(part("Lettera al condominio"), date: .name, text: "Preventivo del 3 marzo 2024 per il condominio")
        expect(kept.parts.desc, "Lettera al condominio", "nome chiaro tenuto")
        let again = LocalNaming.improve(part("Scan caldaia 09"), date: .name, text: "")
        if !again.remembered || again.parts.ente != "Rossi Impianti" { fail("correzione non riusata") }
        for (text, want) in [("Referto esami di laboratorio paziente", "Referto"), ("Contratto di locazione ad uso abitativo", "Contratto affitto"),
                             ("CEDOLINO PAGA mese di gennaio", "Busta paga"), ("Carta d’imbarco volo per Milano", "Carta d'imbarco")] {
            expect(LocalNaming.guess(text)?.desc ?? "niente", want, "testo «\(text)»")
        }
        if LocalNaming.guess("Caro diario, oggi sono andata al mare con gli amici") != nil { fail("documento inventato") }
        if LocalNaming.date(in: "nato il 12/05/1990 a Ragusa") != nil { fail("data di nascita presa per data del documento") }
        if LocalNaming.date(in: "Emessa il 3 marzo 2024").map(Renamer.dayFormat.string) != "2024-03-03" { fail("data scritta a parole") }

        // Cartelle di partenza.
        var plan = FolderPlan()
        plan.match(existing: ["3. Appartamento", "SALUTE", "Musica"])
        plan.spenti = ["viaggi"]
        prefs.save(style: .dataPrima, plan: plan, usesClaude: false)
        for (name, kind, want) in [("bolletta enel marzo", "Documenti", "3. Appartamento/Bollette"), ("referto sangue", "Documenti", "SALUTE/Documenti medici"),
                                   ("tesi capitolo 2", "Documenti", "Scuola e lavoro/Studio"), ("boarding pass", "Documenti", "Altro/Biglietti e prenotazioni"),
                                   ("estratto conto", "Documenti", "Soldi/Banca"), ("IMG_0042", "Immagini", "Foto e video/Senza data"),
                                   ("cose varie", "Documenti", "Altro/Documenti")] {
            let t = Organizer.localTopic(name: name, kind: kind, modified: nil)
            expect("\(t.macro)/\(t.mini)", want, "cartella di «\(name)»")
        }
        prefs.save(style: .enteFirst, plan: nil, usesClaude: true)
        expect(Organizer.localTopic(name: "Fattura_Enel_marzo", kind: "Documenti", modified: nil).macro, "Amministrazione", "regole di sempre")

        // Primo avvio: chi usava già l'app non vede domande, chi parte da zero sì (anche se chiude a metà).
        func fresh(_ n: String) -> NamingPrefs {
            let d = UserDefaults(suiteName: "neatnik-prova-\(n)")!
            d.removePersistentDomain(forName: "neatnik-prova-\(n)")
            return NamingPrefs(defaults: d, file: FileManager.default.temporaryDirectory.appendingPathComponent("neatnik-prova-\(n).json"))
        }
        let old = fresh("vecchio"), new = fresh("nuovo")
        if old.needsSetup(alreadyUsed: true) || !old.usesClaude || !old.style.isOriginal { fail("chi usava già l'app") }
        if !new.needsSetup(alreadyUsed: false) || !new.needsSetup(alreadyUsed: true) || new.usesClaude { fail("app nuova") }
        new.save(style: .semplice, plan: FolderPlan(), usesClaude: false)
        if new.needsSetup(alreadyUsed: false) { fail("domanda ripetuta") }
        // Ogni sezione ricorda il suo formato, anche riaprendo l'app.
        let d = UserDefaults(suiteName: "neatnik-prova-sezioni")!
        d.removePersistentDomain(forName: "neatnik-prova-sezioni")
        let spare = FileManager.default.temporaryDirectory.appendingPathComponent("neatnik-prova-sezioni.json")
        let first = NamingPrefs(defaults: d, file: spare)
        if NamingSection.allCases.contains(where: { first.asked($0) || !first.names($0).file.isOriginal || first.names($0).cartelle != .iniziale }) { fail("formati di partenza") }
        if first.names(.rename).originale || first.names(.organize).originale || !first.names(.convert).originale || !first.names(.compress).originale { fail("nome originale di partenza") }
        first.save(SectionNames(file: .dataPrima, originale: false), for: .convert)
        first.save(SectionNames(file: .enteFirst, cartelle: .maiuscolo), for: .organize)
        let again2 = NamingPrefs(defaults: d, file: spare)
        if again2.names(.convert) != SectionNames(file: .dataPrima, originale: false) || again2.names(.organize).cartelle != .maiuscolo { fail("formato non ricordato") }
        if !again2.asked(.convert) || again2.asked(.rename) || !again2.names(.rename).file.isOriginal { fail("sezioni confuse tra loro") }
        d.removePersistentDomain(forName: "neatnik-prova-sezioni")
        print("Stile dei nomi ok: \(styles.count) combinazioni rilette uguali, correzioni, testo dei documenti, cartelle e primo avvio")
    }

    /// Cartelle e nomi dei file che nascono in Converti e Comprimi.
    private static func sectionTest() {
        func fail(_ s: String) -> Never { print("ERRORE formato per sezione: \(s)"); exit(1) }
        for (style, name, want) in [(FolderStyle.iniziale, "BOLLETTE LUCE", "Bollette luce"), (.parole, "bollette di casa", "Bollette di Casa"),
                                    (.parole, "FATTURE INPS", "Fatture INPS"), (.parole, "eSpring listini", "eSpring Listini"),
                                    (.parole, "3. BUSINESS", "3. BUSINESS"), (.parole, "DI TUTTO", "Di Tutto"),
                                    (.maiuscolo, "Bollette di casa", "BOLLETTE DI CASA"), (.maiuscolo, "eSpring listini", "eSpring LISTINI"),
                                    (.invariato, "Bollette LUCE", "Bollette LUCE")] {
            let got = style.apply(name)
            if got != want { fail("«\(name)» → «\(got)», atteso «\(want)»") }
            if style.apply(got) != got { fail("«\(got)» cambia ancora") }
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("neatnik-nomi-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func file(_ n: String) -> URL { let u = dir.appendingPathComponent(n); fm.createFile(atPath: u.path, contents: Data("prova".utf8)); return u }
        let a = file("bolletta_enel 15.03.24.tiff"), b = file("bolletta_enel 20.03.24.tiff"), c = file("2024-05 Reso.bmp"), e = file("fattura_enel 15.04.24.rtf")
        _ = file("[Enel] 2024-04 Fattura.pdf")   // occupa il nome della quarta
        let list = [(a, "pdf"), (b, "pdf"), (c, "jpg"), (e, "pdf")].map { OutputNames.Source(url: $0.0, ext: $0.1) }
        let got = OutputNames.assign(list, parts: OutputNames.read(list, style: .enteFirst), style: .enteFirst)
        for (u, want) in [(a, "[Enel] 2024-03 Bolletta 1"), (b, "[Enel] 2024-03 Bolletta 2"), (c, "2024-05 Reso"), (e, "[Enel] 2024-04 Fattura 2")] where got[u] != want {
            fail("«\(u.lastPathComponent)» → «\(got[u] ?? "niente")», atteso «\(want)»")
        }
    }
}
