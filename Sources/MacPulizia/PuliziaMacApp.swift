import SwiftUI
import AppKit
import ImageIO
import PDFKit
import CoreText
import UniformTypeIdentifiers

struct PuliziaMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Neatnik") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, idealWidth: 1150, minHeight: 640, idealHeight: 780)
                .modifier(NamingSheet(model: model))
        }
        .defaultSize(width: 1150, height: 780)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Impostazioni…") { NamingCenter.shared.show(.names) }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains("--dash-test") {
            MainActor.assumeIsolated { UITest.dashboard() }
        } else if CommandLine.arguments.contains("--ui-test") {
            MainActor.assumeIsolated { UITest.run() }
        } else if CommandLine.arguments.contains("--self-test") {
            SelfTest.run()
        } else {
            // Prima di tutto il resto: dopo, le tracce dell'app esisterebbero già.
            MainActor.assumeIsolated { NamingCenter.shared.checkFirstRun() }
            DashStore.live = true
            PuliziaMacApp.main()
        }
    }
}

/// Prova automatica usata da GitHub Actions: esegue l'analisi (sola lettura)
/// e stampa un riepilogo, senza aprire finestre.
enum SelfTest {
    /// Sezione «Foto»: i calcoli, senza aprire la libreria.
    static func photoTest() {
        func fail(_ m: String) -> Never { print("ERRORE foto: \(m)"); exit(1) }
        let side = 512
        // Riquadri netti (a fuoco), sfumatura dolce (sfocata), grigio uniforme (non giudicabile).
        let sharp = (0..<(side * side)).map { UInt8((($0 % side) / 16 + ($0 / side) / 16) % 2 == 0 ? 40 : 210) }
        let soft = (0..<(side * side)).map { UInt8(127 + 90 * sin(Double($0 % side) / 40)) }
        guard let a = PhotoMath.sharpness(sharp, width: side, height: side), a > PhotoMath.blurLimit,
              let b = PhotoMath.sharpness(soft, width: side, height: side), b < PhotoMath.blurLimit,
              PhotoMath.sharpness([UInt8](repeating: 90, count: side * side), width: side, height: side) == nil else { fail("nitidezza") }
        // Tre scatti vicini e simili, uno diverso, uno simile ma il giorno dopo.
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let look: [Double] = [0, 0.1, 5, 0.2, 0.1]
        let dates = [0, 20, 40, 60, 86_400].map { t0.addingTimeInterval($0) }
        let g = PhotoMath.similarGroups(dates: dates, limit: 0.35, window: 600) { abs(look[$0] - look[$1]) }
        guard g == [[0, 1, 3]] else { fail("gruppi \(g)") }
        var x = PhotoItem(id: "x", name: "x", date: t0), y = PhotoItem(id: "y", name: "y", date: t0)
        x.sharpness = 900; y.sharpness = 20; y.beauty = 0.9
        guard PhotoGroup(items: [y, x]).best == "x" else { fail("consigliata: vince la nitida") }
        y.favorite = true
        guard PhotoGroup(items: [y, x]).best == "y", !y.blurry else { fail("consigliata: vince la preferita") }
        // Scelta: la consigliata e le preferite non si scelgono mai da sole.
        let z = PhotoItem(id: "z", name: "z", date: t0)
        var w = z; w.favorite = true
        let v = PhotoGroup(items: [x, z])
        guard v.best == "x", v.others.map({ $0.id }) == ["z"], PhotoGroup(items: [x, w]).best == "z",
              PhotoGroup(items: [y, w]).others.isEmpty else { fail("scelta nel gruppo") }
        guard PhotoScanner.looksLikeScreenshot("Schermata 2026-01-02.png"), !PhotoScanner.looksLikeScreenshot("IMG_0001.HEIC") else { fail("screenshot") }
        print("Foto: nitidezza, gruppi e foto consigliata ok")
    }

    static func run() {
        let scanner = Scanner(isCancelled: { false }, progress: { _, _ in })
        let r = scanner.run()
        print("Autotest Neatnik")
        print("File esaminati: \(r.filesExamined), solo-cloud saltati: \(r.cloudOnlySkipped), protetti saltati: \(r.protectedSkipped)")
        print("Cartelle Inizio: \(r.homeFolders.map { "\($0.name)=\(Fmt.bytes($0.size))" }.joined(separator: ", "))")
        print("File grandi: \(r.largeFiles.count), doppioni: \(r.duplicates.count) gruppi (\(Fmt.bytes(r.duplicatesReclaimable)))")
        print("Cache: \(r.caches.count) cartelle (\(Fmt.bytes(r.cachesTotal))), installer: \(r.installers.count), residui: \(r.leftovers.count)")
        print("App: \(r.apps.count), poco usate: \(r.unusedApps.count)")
        print("Durata: \(Int(r.duration)) s")
        guard r.filesExamined > 0, !r.apps.isEmpty else {
            print("ERRORE: l'analisi non ha trovato nulla")
            exit(1)
        }
        guard r.duplicates.contains(where: { g in g.files.contains { $0.name.hasPrefix("pulizia-test-dup") } }) else {
            print("ERRORE: i doppioni di prova non sono stati trovati")
            exit(1)
        }
        // Prova di pulizia e ripristino su una copia di prova.
        let fm = FileManager.default
        guard let group = r.duplicates.first(where: { g in g.files.contains { $0.name.hasPrefix("pulizia-test-dup") } }),
              let copy = group.files.first(where: { $0.url != group.suggestedKeep }) else { exit(1) }
        let item = CleanupItem(url: copy.url, size: copy.size, category: .duplicate, reason: "autotest")
        let res = Cleaner.run([item], operationID: UUID(), progress: { _, _ in })
        guard res.moved.count == 1, !fm.fileExists(atPath: copy.url.path),
              fm.fileExists(atPath: res.moved[0].trashPath) else {
            print("ERRORE: spostamento nel Cestino fallito: \(res.failed.map { $0.reason })")
            exit(1)
        }
        print("Spostato nel Cestino: \(res.moved[0].trashPath)")
        if let err = Cleaner.restore(res.moved[0]) {
            print("ERRORE: ripristino fallito: \(err)")
            exit(1)
        }
        guard fm.fileExists(atPath: copy.url.path) else { print("ERRORE: file non ripristinato"); exit(1) }
        print("Ripristinato al suo posto")

        // Riordino: regole locali, spostamento e ripristino.
        let t = Organizer.localTopic(name: "Fattura_Enel_marzo", kind: "Documenti", modified: nil)
        guard t.macro == "Amministrazione", t.mini == "Fatture" else { print("ERRORE: regola fatture"); exit(1) }
        let cvTopic = Organizer.localTopic(name: "CV Mario 2024", kind: "Documenti", modified: nil)
        let notCV = Organizer.localTopic(name: "cvbanca", kind: "Documenti", modified: nil)
        guard cvTopic.mini == "Curriculum", notCV.mini != "Curriculum" else { print("ERRORE: regola CV"); exit(1) }
        let downloads = OrgFolder.downloads.url
        try? fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let sample = downloads.appendingPathComponent("pulizia-test-ricevuta.txt")
        try? "ricevuta di prova".write(to: sample, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: sample.path)
        let collected = Organizer.collect(in: downloads)
        guard var of = collected.files.first(where: { $0.name == sample.lastPathComponent }) else {
            print("ERRORE: file di prova non raccolto"); exit(1)
        }
        print("Proposta locale: \(of.macro) / \(of.mini)")
        of.macro = "Prova"; of.mini = "Sotto prova"
        let moved = Organizer.apply([of], root: downloads, operationID: UUID(), progress: { _, _ in })
        guard moved.moved.count == 1, fm.fileExists(atPath: downloads.appendingPathComponent("Prova/Sotto prova/pulizia-test-ricevuta.txt").path) else {
            print("ERRORE: riordino fallito \(moved.failed.map { $0.reason })"); exit(1)
        }
        guard Cleaner.restore(moved.moved[0]) == nil, fm.fileExists(atPath: sample.path) else { print("ERRORE: ripristino riordino"); exit(1) }
        try? fm.removeItem(at: sample)
        try? fm.removeItem(at: downloads.appendingPathComponent("Prova"))
        print("Riordino e ripristino ok")

        // Scambio con Claude in chat: esporta, proposta d'esempio, importa.
        var chatFiles = [OrgFile(id: 0, url: downloads.appendingPathComponent("a.pdf"), size: 1, modified: nil, kind: "Documenti", macro: "Documenti", mini: "2024"),
                         OrgFile(id: 1, url: downloads.appendingPathComponent("b.txt"), size: 1, modified: nil, kind: "Documenti", macro: "Documenti", mini: "2024")]
        guard case .success(let inv) = ChatHandoff.export(files: chatFiles, folderChoice: .downloads, withExcerpt: false),
              fm.fileExists(atPath: inv.path) else { print("ERRORE: esportazione inventario"); exit(1) }
        let proposal = #"{"versione":1,"cartella":"Download","assegnazioni":[{"nome":"a.pdf","macro":"Lavoro","mini":"../Clienti/Rossi"},{"nome":"sconosciuto.doc","macro":"X","mini":"Y"}]}"#
        try? proposal.write(to: ChatHandoff.proposalURL(.downloads), atomically: true, encoding: .utf8)
        var noGroups: [SimilarGroup] = []
        var noDirs: [OrgDir] = []
        guard case .success(let imp) = ChatHandoff.importProposal(from: ChatHandoff.proposalURL(.downloads), into: &chatFiles, similar: &noGroups, dirs: &noDirs, folderChoice: .downloads),
              imp.applied == 1, imp.unknown == ["sconosciuto.doc"], chatFiles[0].macro == "Lavoro",
              !chatFiles[0].mini.contains("/"), !chatFiles[0].mini.contains("..") else { print("ERRORE: importazione proposta \(chatFiles[0].mini)"); exit(1) }
        try? fm.removeItem(at: Safety.home.appendingPathComponent("PuliziaMac"))
        print("Scambio con Claude in chat ok (mini ripulito: \(chatFiles[0].mini))")

        archiveTest()
        compressTest()
        renameTest()
        namingTest()
        extrasTest()
        organizeExtrasTest()
        mergeTest()
        updaterTest()
        previewTest()
        convertTest()
        deepFolderTest()
        ocrTest()
        dropTest()
        autoRulesTest()
        photoTest()
        mailTest()
        dashTest()
        feedbackTest()
        diskTest()

        // Lettura di una risposta di Claude d'esempio.
        let sampleResponse = #"{"stop_reason":"end_turn","usage":{"input_tokens":1000,"output_tokens":200},"content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"assignments\":[{\"id\":0,\"macro\":\"Lavoro\",\"mini\":\"Clienti/Rossi\"}]}"}]}"#
        guard let parsed = try? ClaudeClient.parse(Data(sampleResponse.utf8)), parsed.0[0]?.0 == "Lavoro",
              parsed.0[0]?.1 == "Clienti-Rossi" else { print("ERRORE: lettura risposta Claude"); exit(1) }
        print("Risposta Claude d'esempio letta, costo \(parsed.1.cost)")

        // Le regole di sicurezza devono rifiutare questi percorsi.
        let home = Safety.home
        let mustRefuse: [URL] = [
            home, home.appendingPathComponent("Documents"), home.appendingPathComponent("Library"),
            home.appendingPathComponent("Library/Caches"), home.appendingPathComponent("Library/Keychains/login.keychain-db"),
            home.appendingPathComponent("Library/Caches/com.apple.Safari"),
            home.appendingPathComponent("Pictures/Photos Library.photoslibrary"),
            URL(fileURLWithPath: "/System/Library"), URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Safari.app"), URL(fileURLWithPath: "/usr/bin/tmutil")
        ]
        for u in mustRefuse {
            guard let why = Cleaner.refusalReason(for: u) else {
                print("ERRORE: le regole non proteggono \(u.path)")
                exit(1)
            }
            print("Protetto: \(u.path) → \(why)")
        }
        print("OK")
    }

    /// Salute del Mac, app all'avvio e icone delle cartelle.
    /// Organizza 1.1: regole, cartella scelta (anche sottocartelle), nome nuovo, file recenti, scambio con Claude.
    static func organizeExtrasTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE Organizza 1.1: \(t)"); exit(1) }
        let old = Date().addingTimeInterval(-86_400 * 30)
        func make(_ u: URL, _ text: String, oldDate: Bool = true) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
            if oldDate { try? fm.setAttributes([.modificationDate: old], ofItemAtPath: u.path) }
        }

        // 1. Regole (come Hazel): maiuscole e accenti non contano, il tipo sì.
        let r = OrgRule(contiene: "Enegan, bollétta", tipo: "Documenti", macro: "7. PERSONALE", mini: "Bollette casa", ente: "Enegan")
        let f1 = OrgFile(id: 0, url: URL(fileURLWithPath: "/tmp/Fattura ENEGAN luglio.pdf"), size: 1, modified: nil, kind: "Documenti", macro: "A", mini: "B")
        let f2 = OrgFile(id: 1, url: URL(fileURLWithPath: "/tmp/BOLLETTA acqua.pdf"), size: 1, modified: nil, kind: "Documenti", macro: "A", mini: "B")
        let f3 = OrgFile(id: 2, url: URL(fileURLWithPath: "/tmp/enegan.jpg"), size: 1, modified: nil, kind: "Immagini", macro: "A", mini: "B")
        guard r.matches(f1), r.matches(f2), !r.matches(f3) else { fail("regole") }
        var off = r; off.attiva = false
        guard !off.matches(f1), OrgRules.first(for: f1, in: [off, r])?.id == r.id else { fail("regola spenta") }
        guard OrgRules.suggestedTerm(for: f1) == "Fattura" || OrgRules.suggestedTerm(for: f1) == "ENEGAN" || !OrgRules.suggestedTerm(for: f1).isEmpty else { fail("parola suggerita") }
        print("Regole ok: \(r.summary)")

        // 2. File recenti (come Sparkle): restano dove sono.
        let dl = OrgFolder.downloads.url
        let fresh = dl.appendingPathComponent("pt-appena-scaricato.txt")
        make(fresh, "nuovo")
        let withRecent = Organizer.collect(in: dl, keepRecentDays: 3)
        let without = Organizer.collect(in: dl, keepRecentDays: 0)
        guard !withRecent.files.contains(where: { $0.name == fresh.lastPathComponent }), withRecent.skippedRecent >= 1,
              without.files.contains(where: { $0.name == fresh.lastPathComponent }) else { fail("file recenti") }
        try? fm.removeItem(at: fresh)
        print("File recenti lasciati dove sono: ok")

        // 3. Cartella scelta, anche nelle sottocartelle, con nome nuovo.
        let root = OrgFolder.documents.url.appendingPathComponent("pt-scelta")
        try? fm.removeItem(at: root)
        let a = root.appendingPathComponent("fattura enegan.pdf")
        let b = root.appendingPathComponent("Sub/b.txt")
        let c = root.appendingPathComponent("X/Y/c.txt")
        make(a, "fattura"); make(b, "b"); make(c, "c")
        let col = Organizer.collectCustom(root: root, recursive: true, inside: true)
        guard col.files.count == 3,
              let fa = col.files.first(where: { $0.rel == "fattura enegan.pdf" }),
              let fb = col.files.first(where: { $0.rel == "Sub/b.txt" }), fb.macro == "Sub", fb.mini == "",
              let fc = col.files.first(where: { $0.rel == "X/Y/c.txt" }), fc.macro == "X", fc.mini == "Y" else {
            fail("raccolta cartella scelta: \(col.files.map { "\($0.rel)=\($0.place)" })")
        }
        guard Organizer.existingTopics(in: root)["X"] == ["Y"] else { fail("cartelle esistenti nella cartella scelta") }

        // Scambio con Claude: inventario con i nomi, proposta con cartella e nome.
        let target = HandoffTarget.custom(root, destination: root)
        guard case .success(let inv) = ChatHandoff.export(files: col.files, target: target, withExcerpt: false, rename: true, rules: [r]),
              let invText = try? String(contentsOf: inv, encoding: .utf8),
              invText.contains("cartella-scelta"), invText.contains("\"rinomina\" : true"), invText.contains("Enegan"),
              invText.contains("Sub/b.txt") else { fail("inventario della cartella scelta") }
        let proposal = #"{"versione":2,"cartella":"pt-scelta","assegnazioni":[{"percorso":"fattura enegan.pdf","macro":"Bollette","mini":"Luce","descrizione":"Luce","ente":"Enegan","data":"2024-07-03","dopo":"Fattura"},{"percorso":"Sub/b.txt","macro":"X","mini":"Y"}]}"#
        try? proposal.write(to: target.proposalURL, atomically: true, encoding: .utf8)
        var files = col.files
        var noGroups: [SimilarGroup] = []
        var noDirs: [OrgDir] = []
        guard case .success(let imp) = ChatHandoff.importProposal(from: target.proposalURL, into: &files, similar: &noGroups, dirs: &noDirs, target: target),
              imp.applied == 2, imp.renamed == 1,
              let ia = files.first(where: { $0.id == fa.id }), ia.place == "Bollette › Luce", ia.newName.hasPrefix("[Enegan] 2024-07 Luce"),
              ia.newName.hasSuffix(".pdf") else { fail("importazione con nome nuovo \(files.map { $0.newName })") }
        print("Nome nuovo di Claude: \(ia.newName)")

        let op = UUID()
        let res = Organizer.apply(files, source: root, dest: root, recursive: true, operationID: op, progress: { _, _ in })
        let landed = root.appendingPathComponent("Bollette/Luce/" + ia.newName)
        guard res.failed.isEmpty, res.moved.count == 2, fm.fileExists(atPath: landed.path),
              fm.fileExists(atPath: root.appendingPathComponent("X/Y/b.txt").path), fm.fileExists(atPath: c.path),
              !fm.fileExists(atPath: root.appendingPathComponent("Sub").path) else {
            fail("spostamento nella cartella scelta \(res.failed.map { $0.reason }) \(res.moved.map { $0.trashPath })")
        }
        // Fuori dalla cartella scelta: rifiutato.
        let outside = OrgFile(id: 9, url: OrgFolder.desktop.url.appendingPathComponent("x.txt"), size: 1, modified: nil, kind: "Altro", macro: "A", mini: "B")
        guard Organizer.refusalReason(outside, source: root, dest: root, recursive: true) != nil,
              Organizer.refusalReason(outside, source: Safety.home, dest: root, recursive: true) != nil else { fail("file fuori dalla cartella accettato") }
        for e in res.moved.reversed() {
            if let err = Cleaner.restore(e) { fail("ripristino \(e.name): \(err)") }
        }
        guard fm.fileExists(atPath: a.path), fm.fileExists(atPath: b.path), fm.fileExists(atPath: c.path) else { fail("ripristino cartella scelta") }
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: ChatHandoff.folder)
        print("Cartella scelta, nome nuovo e ripristino ok")
    }

    /// Unisci cartelle doppie: mappa, proposta, controlli, unione senza sovrascrivere, Cestino e ripristino.
    /// Cartelle profonde: le sottocartelle (anni, mesi) restano quando Claude cambia macro/mini.
    /// 1.10: maiuscole automatiche, spazio recuperato, proposta per un'altra cartella.
    static func autoRulesTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE regole automatiche: \(t)"); exit(1) }
        // 1.10.6: tra doppioni si tiene la copia già sistemata, anche se più recente.
        let h = Safety.home
        let messy = FileEntry(url: h.appendingPathComponent("Downloads/Liberatoria Santander.pdf"), size: 10, modified: Date(timeIntervalSince1970: 1_600_000_000))
        let inbox = FileEntry(url: h.appendingPathComponent("Documents/INBOX/Liberatoria Santander (1).pdf"), size: 10, modified: Date(timeIntervalSince1970: 1_600_000_100))
        let tidy = FileEntry(url: h.appendingPathComponent("Documents/7. PERSONALE/Mamma/[Santander] 2025-06 Liberatoria.pdf"), size: 10, modified: Date(timeIntervalSince1970: 1_700_000_000))
        let dg = DuplicateGroup(size: 10, files: [messy, inbox, tidy])
        if dg.suggestedKeep != tidy.url { fail("doppioni: da tenere \(dg.suggestedKeep?.path ?? "nessuno"), attesa la copia sistemata") }
        let plain = DuplicateGroup(size: 10, files: [FileEntry(url: h.appendingPathComponent("Documents/a/x.pdf"), size: 10, modified: Date(timeIntervalSince1970: 2)),
                                                    FileEntry(url: h.appendingPathComponent("Documents/b/x.pdf"), size: 10, modified: Date(timeIntervalSince1970: 1))])
        if plain.suggestedKeep?.path.hasSuffix("/b/x.pdf") != true { fail("doppioni alla pari: attesa la copia più vecchia") }
        let cases = ["Bollette Luce": "Bollette luce", "BOLLETTE LUCE": "Bollette luce", "3. BUSINESS": "3. BUSINESS",
                     "FIN": "FIN", "eSpring prodotti": "eSpring prodotti", "FATTURE INPS": "Fatture INPS", "2008": "2008",
                     "SPEECH": "Speech", "Corsi SPEECH": "Corsi speech", "Isabella Sammito": "Isabella Sammito",
                     "FOTO ISABELLA SAMMITO": "Foto Isabella Sammito", "5° GIF DI MUSCOLAZIONE": "5° GIF di muscolazione"]
        for (a, b) in cases where Organizer.sentenceCase(a) != b { fail("\(a) → \(Organizer.sentenceCase(a)), atteso \(b)") }
        if Organizer.sentenceCase("Mario Rossi", keep: ["Mario", "Rossi"]) != "Mario Rossi" { fail("nomi propri") }
        // Rinomina: gli enti dei file nella cartella (es. «[Brian Tracy] …») restano maiuscoli anche se il dizionario li conosce.
        if Organizer.sentenceCase("Brian Tracy", keep: ["Brian", "Tracy"], isCommon: { _ in true }) != "Brian Tracy" { fail("enti nelle cartelle") }
        // Parole sconosciute al dizionario = nomi propri (qui un dizionario finto).
        let known: Set<String> = ["corsi", "video", "prodotti", "speech"]
        let fake: (String) -> Bool = { known.contains($0) }
        for (a, b) in ["CORSI AMWAY": "Corsi Amway", "AMWAY": "Amway", "Video Prodotti": "Video prodotti", "Corsi SPEECH": "Corsi speech",
                       "Napoleon Hill": "Napoleon Hill", "Wayne W. Dyer": "Wayne W. Dyer", "Corsi Video": "Corsi video"]
            where Organizer.sentenceCase(a, isCommon: fake) != b { fail("\(a) → \(Organizer.sentenceCase(a, isCommon: fake)), atteso \(b)") }
        let op = UUID()
        let log = [LogEntry(operationID: op, date: Date(), originalPath: "/a", trashPath: "/t/a", size: 1000, category: "Doppioni"),
                   LogEntry(operationID: op, date: Date(), originalPath: "/b", trashPath: "/b2", size: 5000, category: "Riordino"),
                   LogEntry(operationID: op, date: Date(), originalPath: "/c", trashPath: "/t/c", size: 3000, category: "Compressione",
                            replacementPath: "/c2", newSize: 1000)]
        if SpaceSaved.total(log) != 3000 { fail("spazio recuperato \(SpaceSaved.total(log))") }
        // 1.10.3: un file appena arrivato resta fuori da Rinomina, ma si vede e si può includere.
        let fresh = Safety.home.appendingPathComponent("Documents/recente-test", isDirectory: true)
        try? fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        fm.createFile(atPath: fresh.appendingPathComponent("fattura lifegate.pdf").path, contents: Data("%PDF-1.4".utf8))
        let without = Renamer.collect(root: fresh, recursive: false)
        let with = Renamer.collect(root: fresh, recursive: false, includeRecent: true)
        if without.recent.count != 1 || !without.files.isEmpty || with.files.count != 1 {
            fail("file recente: fuori \(without.recent.count), elenco \(without.files.count) / \(with.files.count)")
        }
        try? fm.removeItem(at: fresh)
        // 1.10.4: registro grande + cartelle rinominate non deve bloccare l'app (prima: rotellina, ⌘Q inutile).
        MainActor.assumeIsolated {
            let saved = try? Data(contentsOf: CleanupLog.fileURL)
            let m = AppModel()
            let opBig = UUID()
            m.log = (0..<20_000).map { k in
                LogEntry(operationID: opBig, date: Date(), originalPath: "/tmp/nn/Corso/sub\(k % 3)/f\(k).gif",
                         trashPath: "/tmp/nn/Corso/sub\(k % 3)/g\(k).gif", size: 10, category: "Rinomina")
            }
            let start = Date()
            m.appendFolderRenames((0..<3).map { k in
                LogEntry(operationID: opBig, date: Date(), originalPath: "/tmp/nn/Corso/sub\(k)", trashPath: "/tmp/nn/Corso/Sub \(k)",
                         size: 0, category: "Rinomina cartella")
            })
            let took = Date().timeIntervalSince(start)
            if saved != nil { try? saved!.write(to: CleanupLog.fileURL) } else { try? fm.removeItem(at: CleanupLog.fileURL) }
            if took > 5 { fail("registro con 20.000 righe e 3 cartelle rinominate: \(String(format: "%.1f", took)) s") }
            if m.log[1].trashPath != "/tmp/nn/Corso/Sub 1/g1.gif" { fail("registro non aggiornato: \(m.log[1].trashPath)") }
            print("Registro grande con cartelle rinominate: \(String(format: "%.2f", took)) s")
        }
        // Due cartelle «Pagamenti»: la proposta dice quale.
        let base = Safety.home.appendingPathComponent("Documents/doppia-test", isDirectory: true)
        let one = base.appendingPathComponent("A/Pagamenti"), two = base.appendingPathComponent("B/Pagamenti")
        for d in [one, two] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        fm.createFile(atPath: one.appendingPathComponent("x.pdf").path, contents: Data("x".utf8))
        let prop = base.appendingPathComponent("proposta.json"), inv = base.appendingPathComponent("inventario.json")
        try? #"{"versione":2,"cartella":"Pagamenti","percorso":"\#(one.path)","assegnazioni":[{"percorso":"x.pdf","macro":"Banca","mini":""}]}"#
            .write(to: prop, atomically: true, encoding: .utf8)
        if ChatHandoff.otherFolder(proposal: prop, inventory: inv, here: two.path)?.standardizedFileURL.path != one.standardizedFileURL.path {
            fail("proposta per l'altra «Pagamenti» non riconosciuta")
        }
        if ChatHandoff.otherFolder(proposal: prop, inventory: inv, here: one.path) != nil { fail("proposta giusta scambiata per sbagliata") }
        // Senza "percorso" nella proposta: decide l'ultimo inventario, se i file sono là.
        try? #"{"versione":2,"cartella":"Pagamenti","assegnazioni":[{"percorso":"x.pdf","macro":"Banca","mini":""}]}"#
            .write(to: prop, atomically: true, encoding: .utf8)
        try? #"{"percorso":"\#(one.path)"}"#.write(to: inv, atomically: true, encoding: .utf8)
        if ChatHandoff.otherFolder(proposal: prop, inventory: inv, here: two.path) == nil { fail("proposta senza percorso") }
        try? fm.removeItem(at: base)
        print("Regole automatiche, spazio recuperato e proposta per un'altra cartella ok")
    }

    static func deepFolderTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE cartelle profonde: \(t)"); exit(1) }
        let root = Safety.home.appendingPathComponent("Documents/profonda-test", isDirectory: true)
        try? fm.removeItem(at: root)
        let old = Date(timeIntervalSince1970: 1_673_308_800)
        for rel in ["Pagamenti/AssegniBancari/Emessi/2008/05_mag/assegno 12.pdf", "Pagamenti/AssegniBancari/Emessi/2009/01_gen/assegno 13.pdf"] {
            let u = root.appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: u.path, contents: Data(rel.utf8))
            try? fm.setAttributes([.modificationDate: old], ofItemAtPath: u.path)
        }
        var c = Organizer.collectCustom(root: root, recursive: true, inside: true)
        guard c.files.count == 2, c.files.allSatisfy({ $0.macro == "Pagamenti" && $0.mini == "AssegniBancari" && $0.sub.hasPrefix("Emessi/") }) else {
            fail("raccolta: \(c.files.map { "\($0.macro)|\($0.mini)|\($0.sub)" })")
        }
        let t = HandoffTarget.custom(root, destination: root)
        try? fm.createDirectory(at: ChatHandoff.folder, withIntermediateDirectories: true)
        let prop = #"{"versione":2,"cartella":"profonda-test","assegnazioni":[{"percorso":"Pagamenti/AssegniBancari/Emessi/2008/05_mag/assegno 12.pdf","macro":"Banca","mini":"Assegni"},{"percorso":"Pagamenti/AssegniBancari/Emessi/2009/01_gen/assegno 13.pdf","macro":"Banca","mini":"Assegni","sottocartella":"2009/../01"}]}"#
        try? prop.write(to: t.proposalURL, atomically: true, encoding: .utf8)
        var noGroups: [SimilarGroup] = []
        var noDirs: [OrgDir] = []
        guard case .success = ChatHandoff.importProposal(from: t.proposalURL, into: &c.files, similar: &noGroups, dirs: &noDirs,
                                                         target: t, keepSub: true) else { fail("importazione") }
        let d0 = Organizer.destinationDir(c.files[0], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        let d1 = Organizer.destinationDir(c.files[1], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        if d0 != "Banca/Assegni/Emessi/2008/05_mag" { fail("sottocartelle perse: \(d0)") }
        if d1 != "Banca/Assegni/2009/01" { fail("sottocartella di Claude: \(d1)") }
        // Mini vuoto = direttamente nella macro: niente «Vari» o cartelle doppie dentro l'anno.
        let prop2 = #"{"versione":2,"cartella":"profonda-test","assegnazioni":[{"percorso":"Pagamenti/AssegniBancari/Emessi/2008/05_mag/assegno 12.pdf","macro":"Atleti","mini":"","sottocartella":"2008"}]}"#
        try? prop2.write(to: t.proposalURL, atomically: true, encoding: .utf8)
        guard case .success = ChatHandoff.importProposal(from: t.proposalURL, into: &c.files, similar: &noGroups, dirs: &noDirs,
                                                         target: t, keepSub: true) else { fail("importazione mini vuoto") }
        let d2 = Organizer.destinationDir(c.files[0], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        if d2 != "Atleti/2008" { fail("mini vuoto: \(d2)") }
        // Cartella anno direttamente nella cartella scelta + macro = ente e mini vuoto: «2009/x.pdf» → «Sky TV/2009».
        let yr = root.appendingPathComponent("2009/sky marzo.pdf")
        try? fm.createDirectory(at: yr.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: yr.path, contents: Data("sky".utf8))
        try? fm.setAttributes([.modificationDate: old], ofItemAtPath: yr.path)
        var c3 = Organizer.collectCustom(root: root, recursive: true, inside: true)
        let prop3 = #"{"versione":2,"cartella":"profonda-test","assegnazioni":[{"percorso":"2009/sky marzo.pdf","macro":"Sky TV","mini":""}]}"#
        try? prop3.write(to: t.proposalURL, atomically: true, encoding: .utf8)
        guard case .success = ChatHandoff.importProposal(from: t.proposalURL, into: &c3.files, similar: &noGroups, dirs: &noDirs,
                                                         target: t, keepSub: true),
              let iy = c3.files.firstIndex(where: { $0.name == "sky marzo.pdf" }) else { fail("importazione anno") }
        let d3 = Organizer.destinationDir(c3.files[iy], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        if d3 != "Sky TV/2009" { fail("cartella anno persa: \(d3)") }
        // Claude mette già l'anno come mini: niente «Compensi/2009/2009».
        let prop4 = #"{"versione":2,"cartella":"profonda-test","assegnazioni":[{"percorso":"2009/sky marzo.pdf","macro":"Compensi","mini":"2009"}]}"#
        try? prop4.write(to: t.proposalURL, atomically: true, encoding: .utf8)
        var c4 = Organizer.collectCustom(root: root, recursive: true, inside: true)
        guard case .success = ChatHandoff.importProposal(from: t.proposalURL, into: &c4.files, similar: &noGroups, dirs: &noDirs,
                                                         target: t, keepSub: true),
              let i4 = c4.files.firstIndex(where: { $0.name == "sky marzo.pdf" }) else { fail("importazione anno doppio") }
        let d4 = Organizer.destinationDir(c4.files[i4], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        if d4 != "Compensi/2009" { fail("anno doppio: \(d4)") }
        // «mantieniSottocartelle»: false = tutti direttamente in macro/mini, anche i file in cartelle profonde.
        let prop5 = #"{"versione":2,"cartella":"profonda-test","mantieniSottocartelle":false,"assegnazioni":[{"percorso":"Pagamenti/AssegniBancari/Emessi/2008/05_mag/assegno 12.pdf","macro":"Collaboratori","mini":"Rossi Mario"}]}"#
        try? prop5.write(to: t.proposalURL, atomically: true, encoding: .utf8)
        guard case .success = ChatHandoff.importProposal(from: t.proposalURL, into: &c4.files, similar: &noGroups, dirs: &noDirs,
                                                         target: t, keepSub: true),
              let i5 = c4.files.firstIndex(where: { $0.name == "assegno 12.pdf" }) else { fail("importazione senza sottocartelle") }
        let d5 = Organizer.destinationDir(c4.files[i5], dest: root).path.replacingOccurrences(of: root.path + "/", with: "")
        if d5 != "Collaboratori/Rossi Mario" { fail("mantieniSottocartelle false: \(d5)") }
        try? fm.removeItem(at: t.proposalURL)
        try? fm.removeItem(at: root)
        print("Cartelle profonde: \(d3), \(d4), \(d5) ok")
        print("Cartelle profonde: anni e mesi mantenuti (\(d0)), sottocartella di Claude ripulita (\(d1)) ok")
    }

    /// 1.12: dischi esterni, provati su tre dischi finti (exFAT, APFS e Mac OS esteso) creati e staccati qui.
    static func diskTest() {
        func fail(_ m: String) -> Never { print("ERRORE dischi: \(m)"); exit(1) }
        // Regole sui percorsi, senza disco.
        func blocked(_ p: String, system: Bool = false) -> Bool {
            ExternalDisk.blockedInside(p.split(separator: "/").map(String.init), hasSystem: system) != nil
        }
        guard !blocked("Foto/2020/a.jpg"), !blocked("Library/Romanzi/a.pdf"), blocked("Library/a.pdf", system: true),
              blocked(".Trashes/501/a.jpg"), blocked("Vecchio Mac/Library/Preferences/x.plist"),
              blocked("Copie/Mac.sparsebundle/bands/1"), blocked("Foto/../../x"),
              blocked("Backups.backupdb/Mac/Latest/a.jpg"), !ExternalDisk.looksLikeTimeMachine(["Backups.backupdb", "Foto"]),
              ExternalDisk.looksLikeTimeMachine(["2024-01-02-101112.previous"]), !ExternalDisk.looksLikeTimeMachine(["2024-01-02 Foto"]),
              ExternalDisk.volume(of: "/Volumes/LaCie/Foto/a.jpg") == "/Volumes/LaCie", ExternalDisk.volume(of: "/Volumes") == nil,
              Renamer.refusal(forRoot: URL(fileURLWithPath: "/Volumes")) != nil,
              Renamer.refusal(forRoot: URL(fileURLWithPath: "/Volumes/Disco che non esiste")) != nil else { fail("regole sui percorsi") }

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("neatnik-dischi-\(UUID().uuidString)")
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        /// Il dispositivo («/dev/disk4s1») del disco montato in quel punto, nil se non è montato.
        func device(of disk: URL) -> String? {
            var info = statfs()
            guard statfs(disk.path, &info) == 0 else { return nil }
            let mount = withUnsafeBytes(of: &info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard mount == disk.path else { return nil }
            return withUnsafeBytes(of: &info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        /// macOS può tenere occupato per un attimo il disco appena usato («Resource busy»): il volume si smonta ma il
        /// dispositivo resta. Si riprova per circa 20 secondi, finché non è staccato davvero.
        func detach(_ disk: URL) -> Bool {
            guard let node = device(of: disk) else { return false }
            for attempt in 1...10 {
                let mounted = device(of: disk) != nil
                if hdiutil(["detach", mounted ? disk.path : node, "-force"]) { return true }
                if device(of: disk) == nil, !fm.fileExists(atPath: node) { return true }
                print("Dischi esterni: \(disk.lastPathComponent) ancora occupato (tentativo \(attempt))")
                Thread.sleep(forTimeInterval: 2)
            }
            return false
        }
        func hdiutil(_ args: [String]) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
        // JHFS+X = Mac OS esteso, distingue maiuscole e minuscole, journaled: il formato dei vecchi dischi Time Machine.
        for format in ["ExFAT", "APFS", "JHFS+X"] {
            let name = "Prova \(format)"
            let image = work.appendingPathComponent("\(format).dmg").path
            let disk = URL(fileURLWithPath: "/Volumes/\(name)", isDirectory: true).standardizedFileURL
            guard hdiutil(["create", "-size", "80m", "-fs", format, "-volname", name, image]),
                  hdiutil(["attach", image]) else { fail("\(format): il disco di prova non si crea") }
            func stop(_ m: String) -> Never { _ = detach(disk); fail("\(format): \(m)") }
            if let why = Renamer.refusal(forRoot: disk) { stop("disco rifiutato: \(why)") }
            guard Cleaner.refusalReason(for: disk) != nil, FolderIcons.refusal(disk) != nil else { stop("il disco intero non è protetto") }

            // Doppioni: due copie sul disco sì, una sul Mac e una sul disco no.
            let folder = disk.appendingPathComponent("Vecchie cose", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let old = Date().addingTimeInterval(-86_400)
            func write(_ u: URL, _ t: String) {
                try? t.write(to: u, atomically: true, encoding: .utf8)
                try? fm.setAttributes([.modificationDate: old], ofItemAtPath: u.path)
            }
            let a = folder.appendingPathComponent("uno.txt"), b = folder.appendingPathComponent("due.txt")
            // Vecchi backup di Time Machine accanto ai file normali: si lavora sul resto, quella cartella non si guarda nemmeno.
            let backups = disk.appendingPathComponent("Backups.backupdb/Mac", isDirectory: true)
            try? fm.createDirectory(at: backups, withIntermediateDirectories: true)
            write(backups.appendingPathComponent("vecchio.txt"), "stesso contenuto")
            write(disk.appendingPathComponent("tmbootpicker.efi"), "residuo di Time Machine")
            // Il disco si ricollega, così lo stato si rilegge da capo con i residui presenti.
            guard detach(disk), hdiutil(["attach", image]) else { stop("non si ricollega") }
            ExternalDisk.forget()
            guard Renamer.refusal(forRoot: disk) == nil, Renamer.refusal(forRoot: backups) != nil,
                  Cleaner.refusalReason(for: backups.deletingLastPathComponent()) != nil,
                  Organizer.existingTopics(in: disk)["Backups.backupdb"] == nil,
                  !Renamer.collectFolders(root: disk, recursive: true).contains(where: { $0.rel.hasPrefix("Backups") }),
                  !Renamer.collect(root: disk, recursive: true).files.contains(where: { $0.url.path.contains("Backups.backupdb") }) else { stop("vecchi backup non protetti") }
            let onMac = work.appendingPathComponent("mac.txt")
            write(a, "stesso contenuto"); write(b, "stesso contenuto"); write(onMac, "stesso contenuto")
            let scanner = Scanner(isCancelled: { false }, progress: { _, _ in })
            let scan = scanner.scanFolders([disk, onMac])
            guard scan.duplicates.count == 1, scan.duplicates[0].files.count == 2 else { stop("doppioni \(scan.duplicates.map { $0.files.count })") }

            // Una cartella che non si legge si segnala, non sembra vuota (solo APFS: exFAT non ha permessi).
            if format == "APFS" {
                let shut = disk.appendingPathComponent("Chiusa", isDirectory: true)
                try? fm.createDirectory(at: shut, withIntermediateDirectories: true)
                try? fm.setAttributes([.posixPermissions: 0], ofItemAtPath: shut.path)
                let closed = (try? fm.contentsOfDirectory(atPath: shut.path)) == nil   // con i proprietari ignorati può restare leggibile
                _ = FolderReader.drain()
                _ = Organizer.collectCustom(root: disk, recursive: true, inside: true)
                let seen = FolderReader.drain()
                guard !closed || (seen.count == 1 && FolderReader.posixCode(seen[0].error) == EACCES) else { stop("cartella illeggibile non segnalata: \(seen.map(\.error))") }
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut.path)
                try? fm.removeItem(at: shut)
            }

            // Cestino del disco e ripristino.
            let res = Cleaner.run([CleanupItem(url: b, size: 16, category: .duplicate, reason: "prova")], operationID: UUID(), progress: { _, _ in })
            guard let entry = res.moved.first, !fm.fileExists(atPath: b.path) else { stop("Cestino: \(res.failed.map(\.reason))") }
            guard entry.trashPath.hasPrefix(disk.path + "/") else { stop("Cestino sul disco sbagliato: \(entry.trashPath)") }
            if let e = Cleaner.restore(entry) { stop("ripristino: \(e)") }
            guard fm.fileExists(atPath: b.path) else { stop("file non ripristinato") }

            // Riordino dentro il disco, mai verso il Mac.
            var c = Organizer.collectCustom(root: disk, recursive: true, inside: true)
            guard c.files.count == 2 else { stop("raccolti \(c.files.count) file") }
            for i in c.files.indices { c.files[i].macro = "Archivio"; c.files[i].mini = "Testi"; c.files[i].sub = "" }
            let toMac = Organizer.apply(c.files, source: disk, dest: OrgFolder.documents.url, recursive: true, operationID: UUID(), progress: { _, _ in })
            guard toMac.moved.isEmpty else { stop("file passati sul Mac") }
            let moved = Organizer.apply(c.files, source: disk, dest: disk, recursive: true, operationID: UUID(), progress: { _, _ in })
            guard moved.moved.count == 2, fm.fileExists(atPath: disk.appendingPathComponent("Archivio/Testi/uno.txt").path) else {
                stop("riordino: \(moved.failed.map(\.reason))")
            }
            for e in moved.moved { if let why = Cleaner.restore(e) { stop("annulla riordino: \(why)") } }

            // Un file nuovo creato sul Mac arriva intero sul disco.
            guard let staged = try? ExternalDisk.stage(onMac, in: folder), staged != onMac,
                  fm.contentsEqual(atPath: staged.path, andPath: onMac.path) else { stop("copia controllata") }
            try? fm.removeItem(at: staged)

            // Staccato: niente ripristino, con il motivo. In sola lettura: rifiutato.
            guard detach(disk) else { stop("non si stacca") }
            guard Cleaner.restore(entry)?.contains("non è collegato") == true else { stop("disco staccato non riconosciuto") }
            guard hdiutil(["attach", "-readonly", image]) else { fail("\(format): non si ricollega") }
            guard Renamer.refusal(forRoot: disk)?.contains("solo leggere") == true else { stop("sola lettura non riconosciuta") }
            _ = detach(disk)
            print("Dischi esterni (\(format)): doppioni, Cestino, ripristino, riordino, disco staccato e sola lettura ok")
        }
    }

    /// 1.8.0: file e cartelle trascinati. Doppioni e file grandi solo in una cartella, cartella comune, iCloud Drive ammesso.
    static func dropTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE Trascina: \(t)"); exit(1) }
        let root = Safety.home.appendingPathComponent("Documents/drop-test", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root.appendingPathComponent("sotto"), withIntermediateDirectories: true)
        let a = root.appendingPathComponent("piccolo a.txt"), b = root.appendingPathComponent("sotto/piccolo b.txt")
        let c = root.appendingPathComponent("diverso.txt"), e = root.appendingPathComponent("vuoto1.txt"), e2 = root.appendingPathComponent("vuoto2.txt")
        try? "stesso testo".write(to: a, atomically: true, encoding: .utf8)
        try? "stesso testo".write(to: b, atomically: true, encoding: .utf8)
        try? "altro".write(to: c, atomically: true, encoding: .utf8)
        fm.createFile(atPath: e.path, contents: Data()); fm.createFile(atPath: e2.path, contents: Data())
        let scan = Scanner(isCancelled: { false }, progress: { _, _ in }).scanFolders([root])
        guard scan.duplicates.count == 1, Set(scan.duplicates[0].files.map { $0.url.lastPathComponent }) == ["piccolo a.txt", "piccolo b.txt"] else {
            fail("doppioni nella cartella: \(scan.duplicates.map { $0.files.map { $0.url.lastPathComponent } })")
        }
        guard scan.filesExamined == 5, scan.large.isEmpty else { fail("file esaminati \(scan.filesExamined)") }
        let onlyFiles = Scanner(isCancelled: { false }, progress: { _, _ in }).scanFolders([a, b, a])
        guard onlyFiles.duplicates.count == 1, onlyFiles.duplicates[0].files.count == 2 else { fail("doppioni tra file trascinati") }
        guard FileDrop.commonParent([a, b])?.path == root.standardizedFileURL.path,
              FileDrop.commonParent([b])?.lastPathComponent == "sotto" else { fail("cartella comune") }
        let (dirs, files) = FileDrop.split([root, a, root.appendingPathComponent("manca.txt")])
        guard dirs == [root], files == [a] else { fail("cartelle e file") }
        guard Renamer.refusal(forRoot: Safety.iCloudDrive.appendingPathComponent("Documenti")) == nil,
              Renamer.refusal(forRoot: Safety.home.appendingPathComponent("Library/Caches")) != nil else { fail("iCloud Drive / Libreria") }
        // Converti: solo i file trascinati.
        let found = Converter.find(files: [c, a])
        guard found.items.isEmpty else { fail("converti file trascinati: \(found.items.map { $0.url.lastPathComponent })") }
        // Rinomina cartelle: la più profonda prima, mai sopra una che c'è già, solo maiuscole, ripristino.
        let deep = Renamer.collectFolders(root: root, recursive: true)
        guard deep.map({ $0.rel }) == ["sotto"] else { fail("elenco cartelle \(deep.map { $0.rel })") }
        try? fm.createDirectory(at: root.appendingPathComponent("sotto/anno"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("occupata"), withIntermediateDirectories: true)
        let rr = Renamer.applyFolders([(url: root.appendingPathComponent("sotto"), newName: "Sotto: nuova"),
                                       (url: root.appendingPathComponent("sotto/anno"), newName: "2024"),
                                       (url: root.appendingPathComponent("occupata"), newName: "Sotto- nuova")], operationID: UUID())
        guard rr.moved.count == 2, rr.failed.count == 1,
              fm.fileExists(atPath: root.appendingPathComponent("Sotto- nuova/2024").path),
              fm.fileExists(atPath: root.appendingPathComponent("Sotto- nuova/piccolo b.txt").path) else {
            fail("rinomina cartelle: \(rr.moved.map { $0.trashPath }) \(rr.failed.map { $0.reason })")
        }
        let caseOnly = Renamer.applyFolders([(url: root.appendingPathComponent("occupata"), newName: "Occupata")], operationID: UUID())
        guard caseOnly.moved.count == 1, (try? fm.contentsOfDirectory(atPath: root.path))?.contains("Occupata") == true else { fail("solo maiuscole") }
        guard Cleaner.restore(caseOnly.moved[0]) == nil, (try? fm.contentsOfDirectory(atPath: root.path))?.contains("occupata") == true else { fail("ripristino cartella") }
        try? fm.removeItem(at: root)
        // 1.8.1: zip trovati → aperti in una cartella con lo stesso nome (senza livello doppio), zip nel Cestino e ripristino.
        let zroot = Safety.home.appendingPathComponent("Documents/zip-test", isDirectory: true)
        try? fm.removeItem(at: zroot)
        let pack = zroot.appendingPathComponent("src/pacco", isDirectory: true)
        try? fm.createDirectory(at: pack.appendingPathComponent("dentro"), withIntermediateDirectories: true)
        try? "uno".write(to: pack.appendingPathComponent("uno.txt"), atomically: true, encoding: .utf8)
        try? "due".write(to: pack.appendingPathComponent("dentro/due.txt"), atomically: true, encoding: .utf8)
        let zipURL = zroot.appendingPathComponent("pacco.zip")
        let mk = Process()
        mk.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        mk.arguments = ["-c", "-k", "--keepParent", pack.path, zipURL.path]
        try? mk.run(); mk.waitUntilExit()
        try? fm.removeItem(at: zroot.appendingPathComponent("src"))
        fm.createFile(atPath: zroot.appendingPathComponent("rotto.zip").path, contents: Data("non è uno zip".utf8))
        guard ZipTool.zips(in: [zipURL, zroot.appendingPathComponent("a.pdf")]) == [zipURL] else { fail("zip nell'elenco") }
        let zr = ZipTool.open([zipURL, zroot.appendingPathComponent("rotto.zip")], operationID: UUID(), progress: { _, _ in })
        guard zr.opened.count == 1, zr.failed.count == 1, zr.log.count == 1,
              fm.fileExists(atPath: zroot.appendingPathComponent("pacco/uno.txt").path),
              fm.fileExists(atPath: zroot.appendingPathComponent("pacco/dentro/due.txt").path),
              !fm.fileExists(atPath: zipURL.path), !fm.fileExists(atPath: zroot.appendingPathComponent("pacco 2").path) else {
            fail("apri zip: \((try? fm.contentsOfDirectory(atPath: zroot.path)) ?? []) \(zr.failed.map { $0.reason })")
        }
        guard Cleaner.restore(zr.log[0]) == nil, fm.fileExists(atPath: zipURL.path) else { fail("ripristino dello zip") }
        try? fm.removeItem(at: zroot)
        print("Zip: aperto in «pacco» (senza cartella doppia), zip rovinato segnalato, ripristino ok")
        // 1.8.2: i testi già letti restano in memoria (chiave = percorso, peso, data): la seconda volta non si rilegge.
        let ctxt = Safety.home.appendingPathComponent("Documents/cache-test.txt")
        try? "Fattura Enel marzo".write(to: ctxt, atomically: true, encoding: .utf8)
        let e1 = Organizer.excerpts([(ctxt, "txt")], ocr: false)
        guard let ck = ExcerptCache.key(ctxt, ext: "txt", ocr: false), ExcerptCache.shared.get([ck])[0] == e1[0],
              Organizer.excerpts([(ctxt, "txt")], ocr: false) == e1 else { fail("testi già letti") }
        try? fm.removeItem(at: ctxt)
        // 1.8.1: file dello scanner riconosciuti (vanno in «Da eliminare»), i documenti veri no.
        let junk = ["MaxDesk.ini", "maxdesk.ini2", "MaxDesk 2008-01.ini", "PP11Thumbs.ptn", "PP11Thumbs 2008-01.ptn2", "Thumbs.db"]
        let notJunk = ["Maxdesk manuale.pdf", "thumbs.jpg", "PP11 elenco.txt", "Assegno.ini.pdf"]
        guard junk.allSatisfy({ Organizer.isScannerJunk(URL(fileURLWithPath: "/x/" + $0)) }),
              !notJunk.contains(where: { Organizer.isScannerJunk(URL(fileURLWithPath: "/x/" + $0)) }) else { fail("file dello scanner") }
        print("Trascina: doppioni in una cartella (\(scan.duplicates.count) gruppo), file sparsi, cartella comune ok")
    }

    /// Converti: fax TIFF con estensione .efx → PDF, BMP → JPEG, RTF → PDF, formato chiuso segnalato, conversione e ripristino.
    /// 1.7.2: le scansioni (immagini e PDF senza testo) si leggono col riconoscimento del testo di macOS.
    static func ocrTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE Scansioni: \(t)"); exit(1) }
        let root = Safety.home.appendingPathComponent("Documents/ocr-test", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let w = 1700, h = 900
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 72, nil)
        for (i, line) in ["Compenso istruttore", "Mese di marzo 2024", "Totale euro 350"].enumerated() {
            let attr = NSAttributedString(string: line, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 80, y: h - 180 - i * 200)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        let img = ctx.makeImage()!
        let jpg = root.appendingPathComponent("scansione compenso.jpg")
        let d = CGImageDestinationCreateWithURL(jpg as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, img, nil)
        guard CGImageDestinationFinalize(d) else { fail("scrittura JPEG") }
        let pdf = root.appendingPathComponent("scansione compenso.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 315)
        let pc = CGContext(pdf as CFURL, mediaBox: &box, nil)!
        pc.beginPDFPage(nil); pc.draw(img, in: box); pc.endPDFPage(); pc.closePDF()
        func ok(_ t: String) -> Bool { let l = t.lowercased(); return l.contains("marzo") && l.contains("2024") && l.contains("compenso") }
        let plain = Organizer.excerpt(for: jpg)
        guard plain.isEmpty else { fail("senza OCR l'immagine non va letta") }
        let tj = Organizer.excerpt(for: jpg, ocr: true)
        guard ok(tj) else { fail("JPEG letto: «\(tj)»") }
        let tp = Organizer.excerpt(for: pdf, ocr: true)
        guard ok(tp) else { fail("PDF scansionato letto: «\(tp)»") }
        try? fm.removeItem(at: root)
        print("Scansioni: JPEG «\(tj)» e PDF «\(tp)» letti ok")
    }

    /// 1.8.4: pulsante «Aggiorna»: confronto delle versioni e lettura del titolo della release (senza rete).
    static func updaterTest() {
        func fail(_ t: String) -> Never { print("ERRORE Aggiorna: \(t)"); exit(1) }
        guard UpdateLogic.isNewer("1.8.10", than: "1.8.9"), UpdateLogic.isNewer("1.9", than: "1.8.4"),
              !UpdateLogic.isNewer("1.8.4", than: "1.8.4"), !UpdateLogic.isNewer("1.8.3", than: "1.8.4") else { fail("confronto versioni") }
        let json = Data(#"{"name":"Neatnik 1.8.4 – ultima versione","body":"Versione 1.8.4, compilata automaticamente"}"#.utf8)
        guard UpdateLogic.version(fromReleaseJSON: json) == "1.8.4" else { fail("versione dal titolo della release") }
        guard UpdateLogic.currentBuild > 0, Bundle.main.bundleIdentifier != nil || CommandLine.arguments.contains("--self-test") else { fail("versione in uso") }
        // «Aggiorna» compare da solo: cosa mostra ogni controllo, in silenzio o chiesto a mano.
        func next(_ s: Updater.State, _ found: String?, silent: Bool) -> Updater.State {
            Updater.next(after: s, found: found, current: "2.4.0", silent: silent)
        }
        guard next(.upToDate, "2.4.1", silent: true) == .available("2.4.1"),
              next(.idle, "2.4.1", silent: true) == .available("2.4.1"),
              next(.available("2.4.1"), "2.4.2", silent: true) == .available("2.4.2"),
              next(.available("2.4.1"), nil, silent: true) == .available("2.4.1"),
              next(.idle, nil, silent: true) == .idle, next(.upToDate, "2.4.0", silent: true) == .upToDate,
              next(.checking, "2.4.0", silent: false) == .upToDate else { fail("comparsa automatica") }
        if case .failed = next(.checking, nil, silent: false) {} else { fail("errore del controllo a mano") }
        print("Aggiorna: confronto versioni e titolo della release ok (in uso \(UpdateLogic.currentVersion) build \(UpdateLogic.currentBuild))")
    }

    static func convertTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE Converti: \(t)"); exit(1) }
        let root = Safety.home.appendingPathComponent("Documents/converti-test", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        func picture(gray: Bool, w: Int, h: Int) -> CGImage {
            let cs = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(gray ? CGColor(gray: 1, alpha: 1) : CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(gray ? CGColor(gray: 0, alpha: 1) : CGColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1))
            for k in stride(from: 0, to: h, by: 40) { ctx.fill(CGRect(x: 30, y: k, width: w - 60, height: 12)) }
            return ctx.makeImage()!
        }
        // Fax di 2 pagine (TIFF in bianco e nero) salvato come .efx
        let fax = root.appendingPathComponent("fax vecchio.efx")
        let d = CGImageDestinationCreateWithURL(fax as CFURL, UTType.tiff.identifier as CFString, 2, nil)!
        for _ in 0..<2 {
            CGImageDestinationAddImage(d, picture(gray: true, w: 1728, h: 1100),
                                       [kCGImagePropertyDPIWidth: 204, kCGImagePropertyDPIHeight: 98] as CFDictionary)
        }
        guard CGImageDestinationFinalize(d) else { fail("fax di prova") }
        let bmp = root.appendingPathComponent("foto.bmp")
        let b = CGImageDestinationCreateWithURL(bmp as CFURL, UTType.bmp.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(b, picture(gray: false, w: 900, h: 600), nil)
        guard CGImageDestinationFinalize(b) else { fail("bmp di prova") }
        fm.createFile(atPath: root.appendingPathComponent("chiuso.efx").path, contents: Data([0x45, 0x46, 0x58, 0x00] + [UInt8](repeating: 7, count: 400)))
        try? #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs24 Lettera di prova.\par Seconda riga.}"#.write(to: root.appendingPathComponent("lettera.rtf"), atomically: true, encoding: .utf8)
        let wordText = NSAttributedString(string: "Variazioni legali del contratto\nSeconda pagina di prova.")
        if let docx = try? wordText.data(from: NSRange(location: 0, length: wordText.length),
                                         documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) {
            try? docx.write(to: root.appendingPathComponent("100606_Variazioni Legali"))
        } else { fail("non riesco a creare il Word di prova") }
        fm.createFile(atPath: root.appendingPathComponent("foto.jpg").path, contents: Data("non interessa".utf8))
        // Fax eFax veri: intestazione chiusa (dc fe 88 bd…) seguita dai JPEG delle pagine.
        func jpegData(_ img: CGImage) -> Data {
            let m = NSMutableData()
            let dd = CGImageDestinationCreateWithData(m as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dd, img, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
            _ = CGImageDestinationFinalize(dd)
            return m as Data
        }
        let page = jpegData(picture(gray: false, w: 1253, h: 1744))
        let header = Data(Converter.efxMagic + [0x02, 0, 0, 0] + [UInt8](repeating: 0x11, count: 1970))
        fm.createFile(atPath: root.appendingPathComponent("efax una pagina.efx").path, contents: header + page)
        fm.createFile(atPath: root.appendingPathComponent("efax due pagine.efx").path, contents: header + page + Data([0, 0]) + page)
        // Pagina salvata a strisce (come gli estratti conto Clarima): 8 strisce = 1 pagina A4, poi 3 strisce della seconda.
        var striped = header
        for k in 0..<11 { striped += jpegData(picture(gray: k % 2 == 0, w: 1728, h: 300)) + Data([0]) }
        fm.createFile(atPath: root.appendingPathComponent("efax a strisce.efx").path, contents: striped)

        var found = Converter.find(in: root, recursive: true)
        let byName = { (n: String) in found.items.firstIndex { $0.url.lastPathComponent == n } }
        guard let iFax = byName("fax vecchio.efx"), let iBmp = byName("foto.bmp"), let iClosed = byName("chiuso.efx"),
              let iRtf = byName("lettera.rtf") else { fail("file non trovati: \(found.items.map { $0.url.lastPathComponent })") }
        if byName("foto.jpg") != nil { fail("un JPEG non va proposto") }
        if found.items[iFax].target != .pdf { fail("il fax .efx (TIFF) deve diventare PDF: \(found.items[iFax].what)") }
        if found.items[iBmp].target != .jpeg { fail("la BMP deve diventare JPEG") }
        if found.items[iClosed].target != nil || found.items[iClosed].why.isEmpty { fail("il formato chiuso va solo segnalato") }
        guard let iE1 = byName("efax una pagina.efx"), let iE2 = byName("efax due pagine.efx") else { fail("fax eFax non trovati") }
        if found.items[iE1].target != .jpeg || found.items[iE2].target != .pdf { fail("fax eFax: \(found.items[iE1].what) / \(found.items[iE2].what)") }
        guard let e1 = Converter.prepare(found.items[iE1]), e1.1 == Int64(page.count) else { fail("eFax 1 pagina → JPEG identico") }
        guard let e2 = Converter.prepare(found.items[iE2]), let e2pdf = CGPDFDocument(e2.0 as CFURL), e2pdf.numberOfPages == 2 else { fail("eFax 2 pagine → PDF") }
        guard let iE3 = byName("efax a strisce.efx"), found.items[iE3].target == .pdf,
              let e3 = Converter.prepare(found.items[iE3]), let e3pdf = CGPDFDocument(e3.0 as CFURL), e3pdf.numberOfPages == 2,
              let r1 = e3pdf.page(at: 1)?.getBoxRect(.mediaBox), r1.height / r1.width > 1.3, r1.height / r1.width < 1.5
        else { fail("eFax a strisce: le 11 strisce devono fare 2 pagine, la prima A4") }
        print("Converti: fax eFax → JPEG \(Fmt.bytes(e1.1)) e PDF di 2 pagine \(Fmt.bytes(e2.1))")
        print("Converti: eFax a strisce → 2 pagine (prima \(Int(r1.width))×\(Int(r1.height)) pt)")
        // 1.8.1: assegni senza estensione con la data nel nome («…_21.02»): scansioni PaperMaster Pro e JPEG.
        var pm = Data([0xDC, 0xFE] + [UInt8](repeating: 0x01, count: 0x14)) + Data("PaperMaster Pro".utf8) + Data(repeating: 0, count: 900)
        for k in 0..<11 { pm += jpegData(picture(gray: k % 2 == 0, w: 1728, h: 300)) + Data([0]) }
        let pmURL = root.appendingPathComponent("01_Noleggio Cappello_21.02")
        fm.createFile(atPath: pmURL.path, contents: pm)
        let jpURL = root.appendingPathComponent("02_Iscrizione_03.11")
        fm.createFile(atPath: jpURL.path, contents: page)
        // File «vecchi»: quelli modificati nell'ultimo minuto Rinomina li lascia fuori (potrebbero essere in uso).
        for u in [pmURL, jpURL] { try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: u.path) }
        guard Renamer.realExt(pmURL) == "", Renamer.stem(pmURL) == "01_Noleggio Cappello_21.02",
              Renamer.realExt(URL(fileURLWithPath: "/a/b.PDF")) == "pdf", Renamer.realExt(URL(fileURLWithPath: "/a/b.7z")) == "7z",
              Renamer.realExt(URL(fileURLWithPath: "/a/estratto 2004.03")) == "" else { fail("estensione vera") }
        // «04 Fin Palermo 01 2005-10.02»: «.02» è il giorno della data, non un'estensione.
        let dOld = Renamer.parse(stem: Renamer.stem(URL(fileURLWithPath: "/x/04 Fin Palermo 01 2005-10.02"))).date
        guard let dOld, Renamer.dayFormat.string(from: dOld) == "2005-10-02" else { fail("data con il punto: \(String(describing: dOld))") }
        let noExt = root.appendingPathComponent("03_Carmelo Cascone_01")
        fm.createFile(atPath: noExt.path, contents: pm)
        guard Renamer.sniffExtension(noExt) == "efx" else { fail("file senza estensione PaperMaster") }
        try? fm.removeItem(at: noExt)
        // 1.8.2: intestazione vera degli assegni Sikla (nome a 0x1A, oppure assente) e docx senza estensione.
        let realHead: [UInt8] = [0xDC, 0xFE, 0x8C, 0x68, 0x03, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xDC, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x17, 0x01, 0x00, 0xAC, 0xD2, 0x47]
        guard Converter.isPaperMaster(realHead + [UInt8]("PaperMaster Pro".utf8) + [UInt8](repeating: 0, count: 30)),
              Converter.isPaperMaster(realHead + [UInt8](repeating: 0, count: 40)),
              !Converter.isPaperMaster([0xDC, 0xFE] + [UInt8](repeating: 0x41, count: 60)) else { fail("intestazione PaperMaster reale") }
        let docxNoExt = root.appendingPathComponent("091118_Nuovo Consigl [rich]")
        fm.createFile(atPath: docxNoExt.path, contents: Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 0, count: 30) + Data("[Content_Types].xml word/document.xml".utf8))
        guard Renamer.sniffExtension(docxNoExt) == "docx" else { fail("docx senza estensione") }
        try? fm.removeItem(at: docxNoExt)
        guard Renamer.sniffExtension(pmURL) == "efx", Renamer.sniffExtension(jpURL) == "jpg",
              Renamer.localParts(for: pmURL, modified: nil)?.ext == "efx", Renamer.localParts(for: jpURL, modified: nil)?.ext == "jpg",
              Organizer.kindName(of: pmURL) == "Documenti", Organizer.kindName(of: jpURL) == "Immagini" else {
            fail("riconoscimento senza estensione: \(Renamer.sniffExtension(pmURL) ?? "nil") \(Renamer.sniffExtension(jpURL) ?? "nil")")
        }
        let renPM = Renamer.collect(root: root, recursive: false, only: [pmURL, jpURL])
        guard renPM.files.count == 2, renPM.files.allSatisfy({ !$0.addedExt.isEmpty }) else { fail("Rinomina senza estensione: \(renPM.files.map { $0.name })") }
        found = Converter.find(in: root, recursive: true)
        guard let iPM = byName("01_Noleggio Cappello_21.02"), found.items[iPM].target == .pdf, found.items[iPM].what.hasPrefix("Scansione PaperMaster"),
              let pmPDF = Converter.prepare(found.items[iPM]), let pmDoc = CGPDFDocument(pmPDF.0 as CFURL), pmDoc.numberOfPages == 2 else {
            fail("PaperMaster → PDF: \(found.items.map { $0.url.lastPathComponent })")
        }
        if byName("02_Iscrizione_03.11") != nil { fail("un JPEG senza estensione non va convertito (basta Rinomina)") }
        // PaperMaster con il nome del programma più avanti (0x1A) e 27 strisce di una pagina Letter (come «03 Coni 10 2005-10.03»).
        var coni = Data([0xDC, 0xFE, 0x8C, 0x68, 0x03, 0, 0, 0, 0xFF, 0xFF, 0xDC, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0x17, 0x01, 0, 0xAC, 0xD2, 0x47])
            + Data("PaperMaster Pro".utf8) + Data(repeating: 0, count: 1500)
        for k in 0..<27 { coni += jpegData(picture(gray: true, w: 1275, h: k == 26 ? 13 : 67)) + Data([0, 0]) }
        let coniURL = root.appendingPathComponent("03 Coni 10 2005-10.03")
        fm.createFile(atPath: coniURL.path, contents: coni)
        found = Converter.find(in: root, recursive: true)
        guard let iC = byName("03 Coni 10 2005-10.03"), found.items[iC].what.hasPrefix("Scansione PaperMaster"),
              let cPDF = Converter.prepare(found.items[iC]), let cDoc = CGPDFDocument(cPDF.0 as CFURL), cDoc.numberOfPages == 1 else {
            fail("PaperMaster «Coni» → PDF di 1 pagina: \(found.items.map { "\($0.url.lastPathComponent)=\($0.what)" })")
        }
        guard Renamer.sniffExtension(coniURL) == "efx" else { fail("PaperMaster «Coni» non riconosciuto da Rinomina") }
        try? fm.removeItem(at: cPDF.0); try? fm.removeItem(at: coniURL)
        print("Converti: PaperMaster «Coni» (27 strisce) → PDF di 1 pagina")
        // 1.10.3: PaperMaster senza JPEG, con strisce JBIG (come «IF Variazione punteggio 2005-08.efx»).
        // Striscia di prova 600 × 280 (barre, diagonale, cerchio: 56 806 pixel neri) fatta con il codificatore JBIG di riferimento.
        let jbg = Data(base64Encoded: "AAABAAAAAlgAAAEYAAAAgAgAAwD/AGnoX+VrlQAAaOacwFBQAApREOae3W4oocmm3be0AABzfnfHNgY9m6ty6aV+wADaHWEW1nbhzRuf9HKjcEsqTlYQzRnL7izBHXevi5mmsXM0QSbsuoNHULxTQLKFE4JsPycqnRYX7Yb7XQUtJiYAB1fFR3C2AElRhClVaLo4e+jnXl9tHRdJxLFZH6IloPY4LVLOYM5Uvqe2HmHl3r5iQpMCJFjIa1z7Y4AAAT8t6KKdkMAEg8sHHl/NNleKOF7NwnMTwcX+EeOU7p3wEldzOBer1DqwvjDOwSaE6lAAAAkF23BcwP8CAPMEvuHiqV887OAQ1E2iJO5/1vdn9ko/kvu4AAABbDd+u9+pqf07SsOueiLkE0OI40HXrP7dRWSU9slMcNaWFxcJDduqC7xqv+IVHwkBPQyWf/Du5z5yG7Xo0guiBwBXRLd6fhXOwi0qYaUGPVRfhRY8EeW8F/fXjg2R2+8AAAAOm5dc3ZHOwH93zXmhnz8eAEXoofVABHE1jgmps3/GDUrs+1WFlfMA7hfEOz1Xea9g3JV+e19TkscGOcdc67HeAAHuyJXQAKzoAzAw1oPTfFBzp5Ew/wKSWEm8AAAAGIqtpShEzwXeaNrlbyng/wI=")!
        var pmj = Data([0xDC, 0xFE, 0x78, 0x87, 0, 0, 0, 0, 0xFF, 0xFF, 0xDC, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0x17, 0x01, 0x24, 0x24, 0xC4, 0xE0])
            + Data("PaperMaster Pro".utf8) + Data(repeating: 0, count: 0xBD)
        for _ in 0..<3 { pmj += Data([0xE4, 0x16, 0, 0, 0x0E, 0, 0, 0, 0, 0] + [UInt8](repeating: 0, count: 8)) + jbg }
        let jbigImgs = JBIG.images(in: [UInt8](pmj))
        func blackPixels(_ img: CGImage) -> Int {
            let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            let p = ctx.data!.bindMemory(to: UInt8.self, capacity: img.width * img.height)
            return (0..<(img.width * img.height)).reduce(0) { $0 + (p[$1] < 128 ? 1 : 0) }
        }
        guard jbigImgs.count == 3, jbigImgs.allSatisfy({ $0.width == 600 && $0.height == 280 && blackPixels($0) == 56_806 }) else {
            fail("JBIG: \(jbigImgs.map { "\($0.width)×\($0.height) neri \(blackPixels($0))" })")
        }
        let pmjURL = root.appendingPathComponent("IF Variazione punteggio 2005-08.efx")
        fm.createFile(atPath: pmjURL.path, contents: pmj)
        found = Converter.find(in: root, recursive: true)
        guard let iJ = byName("IF Variazione punteggio 2005-08.efx"), found.items[iJ].target == .pdf,
              found.items[iJ].what.hasPrefix("Scansione PaperMaster"),
              let jPDF = Converter.prepare(found.items[iJ]), let jDoc = CGPDFDocument(jPDF.0 as CFURL), jDoc.numberOfPages == 1,
              let jr = jDoc.page(at: 1)?.getBoxRect(.mediaBox), jr.height / jr.width > 1.3, jr.height / jr.width < 1.5 else {
            fail("PaperMaster JBIG → PDF di 1 pagina: \(found.items.map { "\($0.url.lastPathComponent)=\($0.what)" })")
        }
        print("Converti: PaperMaster con strisce JBIG (3 strisce) → PDF di 1 pagina \(Fmt.bytes(jPDF.1))")
        try? fm.removeItem(at: jPDF.0); try? fm.removeItem(at: pmjURL)
        try? fm.removeItem(at: pmPDF.0)
        try? fm.removeItem(at: pmURL); try? fm.removeItem(at: jpURL)
        found = Converter.find(in: root, recursive: true)
        print("Converti: scansione PaperMaster «…_21.02» → PDF di 2 pagine; JPEG senza estensione lasciato a Rinomina")
        for i in [iFax, iBmp] {
            guard let r = Converter.prepare(found.items[i]) else { fail("prova di conversione \(found.items[i].url.lastPathComponent)") }
            found.items[i].tmp = r.0; found.items[i].newSize = r.1; found.items[i].target = r.2
        }
        guard let pdf = CGPDFDocument(found.items[iFax].tmp! as CFURL), pdf.numberOfPages == 2 else { fail("il PDF del fax non ha 2 pagine") }
        // Word senza estensione (es. «100606_Variazioni Legali»): si riconosce, si legge e diventa PDF.
        guard let iW = byName("100606_Variazioni Legali"), found.items[iW].sniffed == "docx", found.items[iW].target == .pdf else {
            fail("Word senza estensione non trovato: \(found.items.map { "\($0.url.lastPathComponent)=\($0.what)" })")
        }
        let wText = Organizer.excerpt(for: found.items[iW].url)
        guard wText.contains("Variazioni legali del contratto") else { fail("testo del Word senza estensione: «\(wText)»") }
        guard let rw = MainActor.assumeIsolated({ Converter.prepareDocument(found.items[iW]) }),
              let wpdf = PDFDocument(url: rw.0), (wpdf.page(at: 0)?.string ?? "").contains("Variazioni legali") else { fail("Word senza estensione → PDF") }
        print("Converti: Word senza estensione riconosciuto, letto («\(wText.prefix(40))») e trasformato in PDF \(Fmt.bytes(rw.1))")
        guard let r = MainActor.assumeIsolated({ Converter.prepareDocument(found.items[iRtf]) }) else { fail("RTF → PDF") }
        found.items[iRtf].tmp = r.0; found.items[iRtf].newSize = r.1; found.items[iRtf].target = r.2
        print("Converti: fax \(Fmt.bytes(found.items[iFax].size)) → \(Fmt.bytes(found.items[iFax].newSize ?? 0)), BMP \(Fmt.bytes(found.items[iBmp].size)) → \(Fmt.bytes(found.items[iBmp].newSize ?? 0)), RTF → PDF \(Fmt.bytes(r.1))")
        let bmpCopy = root.appendingPathComponent(".prova-bmp.jpg")
        do { try fm.copyItem(at: found.items[iBmp].tmp!, to: bmpCopy) } catch { fail("copia di prova: \(error)") }
        var entries: [LogEntry] = []
        for i in [iFax, iBmp, iRtf] {
            let (e, err) = Converter.apply(found.items[i], operationID: UUID())
            guard let e else { fail("conversione \(found.items[i].url.lastPathComponent): \(err ?? "")") }
            entries.append(e)
        }
        for n in ["fax vecchio.pdf", "lettera.pdf"] where !fm.fileExists(atPath: root.appendingPathComponent(n).path) { fail("manca \(n)") }
        if !fm.fileExists(atPath: root.appendingPathComponent("foto (2).jpg").path) { fail("la BMP convertita non doveva sovrascrivere foto.jpg") }
        for n in ["fax vecchio.efx", "foto.bmp", "lettera.rtf"] where fm.fileExists(atPath: root.appendingPathComponent(n).path) { fail("originale non nel Cestino: \(n)") }
        for e in entries { if let err = Cleaner.restore(e) { fail("ripristino: \(err)") } }
        for n in ["fax vecchio.efx", "foto.bmp", "lettera.rtf"] where !fm.fileExists(atPath: root.appendingPathComponent(n).path) { fail("non ripristinato \(n)") }
        for n in ["fax vecchio.pdf", "foto (2).jpg", "lettera.pdf"] where fm.fileExists(atPath: root.appendingPathComponent(n).path) { fail("convertito rimasto dopo il ripristino: \(n)") }
        // Con un nome nuovo: nasce con quello, e l'annullamento rimette l'originale con il suo.
        found.items[iBmp].tmp = bmpCopy
        let named = Converter.apply(found.items[iBmp], newBase: "2024-03 Disegno", operationID: UUID())
        guard let ne = named.0, fm.fileExists(atPath: root.appendingPathComponent("2024-03 Disegno.jpg").path) else { fail("nome nuovo: \(named.1 ?? "")") }
        if let err = Cleaner.restore(ne) { fail("ripristino con nome nuovo: \(err)") }
        if !fm.fileExists(atPath: root.appendingPathComponent("foto.bmp").path) { fail("originale non tornato con il suo nome") }
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: Converter.workDir)
        print("Converti: riconoscimento dal contenuto, JPEG/PDF, Cestino e ripristino ok")
    }

    static func previewTest() {
        func fail(_ t: String) -> Never { print("ERRORE Anteprima: \(t)"); exit(1) }
        let kinds: [(String, FileKind)] = [("a.pdf", .pdf), ("b.JPG", .immagini), ("c.heic", .immagini), ("d.mov", .video),
                                           ("e.docx", .documenti), ("f.txt", .documenti), ("g.mp3", .audio), ("h.zip", .archivi),
                                           ("i.xyz123", .altro)]
        for (n, k) in kinds where FileKind.of(URL(fileURLWithPath: "/tmp/" + n)) != k { fail("\(n) non è \(k.label)") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pt-preview")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt"), c = dir.appendingPathComponent("c.txt")
        try? "uguale".write(to: a, atomically: true, encoding: .utf8)
        try? "uguale".write(to: b, atomically: true, encoding: .utf8)
        try? "ugualE".write(to: c, atomically: true, encoding: .utf8)
        guard PreviewSheet.sameContent([a, b]).hasPrefix("Contenuto identico") else { fail("copie identiche non riconosciute") }
        guard PreviewSheet.sameContent([a, c]).hasPrefix("Contenuto diverso") else { fail("file diversi presi per uguali") }
        try? FileManager.default.removeItem(at: dir)
        print("Anteprima: tipi di file e confronto del contenuto ok")
    }

    static func mergeTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE Unisci cartelle: \(t)"); exit(1) }
        let base = FolderMerge.root.appendingPathComponent("pt-merge")
        try? fm.removeItem(at: base)
        func make(_ rel: String, _ text: String) {
            let u = base.appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
        make("A/Banche/x.pdf", "a"); make("A/Banche/sub/y.txt", "y"); make("B/Banche/x.pdf", "b"); make("C/Medica/z.txt", "z")
        let map = FolderMerge.buildMap()
        guard let e = map.cartelle.first(where: { $0.percorso == "pt-merge/A/Banche" }), e.file == 2, e.esempi.contains("x.pdf"),
              map.cartelle.contains(where: { $0.percorso == "pt-merge/A/Banche/sub" }) else { fail("mappa") }
        guard case .success = FolderMerge.exportMap(), fm.fileExists(atPath: FolderMerge.mapURL.path) else { fail("esportazione mappa") }
        let proposal = #"{"versione":1,"tipo":"mappa","operazioni":[{"da":"pt-merge/A/Banche","a":"pt-merge/B/Banche","modo":"unisci"},{"da":"pt-merge/C/Medica","a":"pt-merge/B/Salute","modo":"sposta"},{"da":"pt-merge/../x","a":"pt-merge/B"},{"da":"pt-merge/B","a":"pt-merge/B/Dentro"}]}"#
        try? proposal.write(to: FolderMerge.proposalURL, atomically: true, encoding: .utf8)
        guard case .success(let ops) = FolderMerge.readProposal(), ops.count == 4 else { fail("lettura proposta") }
        let planned = FolderMerge.plan(ops)
        guard planned[0].problem == nil, planned[0].merge, planned[0].files.count == 2,
              planned[1].problem == nil, !planned[1].merge,
              planned[2].problem != nil, planned[3].problem != nil else { fail("controlli \(planned.map { $0.problem ?? "ok" })") }
        let res = FolderMerge.apply(planned, operationID: UUID(), progress: { _, _ in })
        guard res.failed.isEmpty, res.moved.count == 3,
              (try? String(contentsOf: base.appendingPathComponent("B/Banche/x.pdf"), encoding: .utf8)) == "b",
              (try? String(contentsOf: base.appendingPathComponent("B/Banche/x 2.pdf"), encoding: .utf8)) == "a",
              fm.fileExists(atPath: base.appendingPathComponent("B/Banche/sub/y.txt").path),
              fm.fileExists(atPath: base.appendingPathComponent("B/Salute/z.txt").path),
              !fm.fileExists(atPath: base.appendingPathComponent("A/Banche").path),
              !fm.fileExists(atPath: base.appendingPathComponent("C/Medica").path) else {
            fail("unione \(res.failed.map { $0.reason }) \(res.moved.map { $0.trashPath })")
        }
        for e in res.moved.reversed() {
            if let err = Cleaner.restore(e) { fail("ripristino \(e.name): \(err)") }
        }
        guard (try? String(contentsOf: base.appendingPathComponent("A/Banche/x.pdf"), encoding: .utf8)) == "a",
              fm.fileExists(atPath: base.appendingPathComponent("A/Banche/sub/y.txt").path),
              fm.fileExists(atPath: base.appendingPathComponent("C/Medica/z.txt").path),
              (try? String(contentsOf: base.appendingPathComponent("B/Banche/x.pdf"), encoding: .utf8)) == "b" else { fail("ripristino") }
        // Nome con lo spazio finale («eBike ») e proposta scritta senza spazio o in NFD.
        make("D/eBike /bici.txt", "bici")
        make("E/Opportunita\u{300}/o.txt", "o")
        let spaced = FolderMerge.plan([FolderMerge.Op(da: "pt-merge/D/eBike", a: "pt-merge/F/eBike"),
                                       FolderMerge.Op(da: "pt-merge/E/Opportunità", a: "pt-merge/F/Opportunità")])
        guard spaced.allSatisfy({ $0.problem == nil && $0.files.count == 1 }) else { fail("spazio finale / NFD \(spaced.map { $0.problem ?? "ok" })") }
        let r2 = FolderMerge.apply(spaced, operationID: UUID(), progress: { _, _ in })
        guard r2.failed.isEmpty, fm.fileExists(atPath: base.appendingPathComponent("F/eBike/bici.txt").path),
              !fm.fileExists(atPath: base.appendingPathComponent("D/eBike ").path) else { fail("spostamento con spazio finale \(r2.failed.map { $0.reason })") }
        guard Archive.matchExisting("eBike", "x", ["eBike ": ["x"]]).0 == "eBike " else { fail("argomento con spazio finale") }
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: ChatHandoff.folder)
        print("Unisci cartelle doppie: mappa, unione, spazi finali, Cestino e ripristino ok")
    }

    static func extrasTest() {
        let fm = FileManager.default
        let b = Health.battery()
        print("Salute: macOS \(Health.macOSVersion), batteria \(b.map { "\($0.percent)%" } ?? "assente"), riavvio \(Health.uptimeDays) giorni fa, aggiornamenti in memoria \(Health.cachedUpdates().items.count)")
        let items = Startup.scan()
        print("App all'avvio: \(items.count) (\(items.prefix(5).map { "\($0.owner): \($0.impact.text)" }.joined(separator: ", ")))")
        if items.contains(where: { $0.label.hasPrefix("com.apple.") }) { print("ERRORE: elementi Apple nell'elenco di avvio"); exit(1) }
        let fake = StartupItem(plist: URL(fileURLWithPath: "/Library/LaunchDaemons/x.plist"), label: "x", program: "", owner: "x", appURL: nil,
                               keepAlive: false, runAtLoad: true, interval: nil, missing: false, userLevel: false, daemon: true)
        if case .success = Startup.disable(fake, operationID: UUID()) { print("ERRORE: disattivato un servizio di sistema"); exit(1) }

        let dir = Safety.home.appendingPathComponent("Documents/icone-test", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var d = FolderIcons.Design()
        for o in FolderIcons.Overlay.allCases {
            d.overlay = o
            if o == .image { d.image = NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app") }
            let img = FolderIcons.render(d, size: 256)
            guard img.size.width == 256, img.tiffRepresentation != nil else { print("ERRORE: icona \(o.rawValue)"); exit(1) }
        }
        if let e = FolderIcons.apply(FolderIcons.render(d, size: 1024), to: dir) { print("ERRORE: icona non applicata: \(e)"); exit(1) }
        let iconFile = dir.appendingPathComponent("Icon\r").path
        guard fm.fileExists(atPath: iconFile) else { print("ERRORE: icona personalizzata non trovata"); exit(1) }
        if let e = FolderIcons.apply(nil, to: dir) { print("ERRORE: ripristino icona: \(e)"); exit(1) }
        if fm.fileExists(atPath: iconFile) { print("ERRORE: icona non rimossa"); exit(1) }
        for bad in [Safety.home, URL(fileURLWithPath: "/System"), URL(fileURLWithPath: "/Applications"),
                    Safety.home.appendingPathComponent("Library/Preferences")] where FolderIcons.refusal(bad) == nil {
            print("ERRORE: icone, cartella non protetta \(bad.path)"); exit(1)
        }
        try? fm.removeItem(at: dir)
        print("Icone cartelle ok: 4 stili disegnati, applicata e tolta")
    }

    /// Rinomina: date dal nome, pulizia, nomi unici, cartelle di progetti saltate, rinomina e ripristino.
    static func renameTest() {
        let fm = FileManager.default
        func fail(_ s: String) -> Never { print("ERRORE rinomina: \(s)"); exit(1) }
        for (stem, exp) in [("Istantanea 2024-03-15 alle 10.32.15", "Schermata"), ("IMG_20240315_103215", "Foto"),
                            ("Copia di fattura_enel 15.03.24 (1)", "Fattura enel"), ("scan0003 referto", "Documento referto")] {
            let p = Renamer.parse(stem: stem)
            let d = Renamer.describe(p.rest, ext: "pdf")
            print("Rinomina: «\(stem)» → data \(p.date.map { Renamer.dayFormat.string(from: $0) } ?? "-"), «\(d)»")
            if exp != "Documento referto" && p.date.map({ Renamer.dayFormat.string(from: $0) }) != "2024-03-15" { fail("data di \(stem)") }
            if d != exp && !(exp == "Foto" && d == "Documento") { fail("descrizione di \(stem): \(d)") }
        }
        // 1.10.5: «[Ente] AAAA-MM Descrizione». I nomi nel formato vecchio si convertono, quelli nuovi restano uguali.
        for (old, new) in [("Rata 2026-01 Saldo", "2026-01 Rata Saldo"), ("2026-01 Rata Saldo", "2026-01 Rata Saldo"),
                           ("Megane rata 07 2005-08", "2005-08 Megane rata 07"), ("2025-06 Liberatoria 1", "2025-06 Liberatoria 1")] {
            let p = Renamer.parse(stem: old)
            let got = Renamer.composeName(RenParts(desc: p.rest.trimmingCharacters(in: .whitespaces), ente: "Santander", date: p.date, dopo: p.after, ext: "pdf"))
            if got != "[Santander] \(new).pdf" { fail("formato nuovo: «\(old)» → «\(got)»") }
        }
        if Renamer.composeName(RenParts(desc: "Goals!", ente: "Brian Tracy", date: nil, dopo: "", ext: "epub")) != "[Brian Tracy] Goals!.epub" {
            fail("nome senza data")
        }
        let root = Safety.home.appendingPathComponent("Documents/rinomina-test", isDirectory: true)
        try? fm.removeItem(at: root)
        let proj = root.appendingPathComponent("progetto", isDirectory: true)
        try? fm.createDirectory(at: proj.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_673_308_800) // 2023-01-10
        let names = ["IMG_20240315_103215.jpg", "Copia di fattura_enel 15.03.24 (1).PDF", "CONTRATTO AFFITTO.docx",
                     "Contratto affitto 2023-01.pdf", "[Enel] Bolletta luce 2024-07 saldo.pdf", "[Enel] Bolletta luce 2024-07.pdf", "Screenshot 2024-03-15 at 10.32.15.png", "uno.md", "Uno (1).MD"]
        for n in names {
            let u = root.appendingPathComponent(n)
            fm.createFile(atPath: u.path, contents: Data(n.utf8))
            try? fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: u.path)
        }
        // File senza estensione: una foto riconosciuta dal contenuto, un testo qualsiasi che resta com'è.
        for (n, bytes) in [("Ginevra - CI Fronte", [UInt8]([0xFF, 0xD8, 0xFF, 0xE0]) + [UInt8](repeating: 0, count: 28)),
                           ("appunti senza tipo", [UInt8]("solo testo, nessun tipo riconoscibile".utf8))] {
            let u = root.appendingPathComponent(n)
            fm.createFile(atPath: u.path, contents: Data(bytes))
            try? fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: u.path)
        }
        fm.createFile(atPath: proj.appendingPathComponent("IMG_1.jpg").path, contents: Data("x".utf8))
        try? fm.setAttributes([.modificationDate: old], ofItemAtPath: proj.appendingPathComponent("IMG_1.jpg").path)
        var c = Renamer.collect(root: root, recursive: true)
        if c.files.contains(where: { $0.url.path.contains("/progetto/") }) { fail("cartella di progetto non saltata") }
        Renamer.assignNames(&c.files, style: .enteFirst)
        let got = Dictionary(uniqueKeysWithValues: c.files.map { ($0.name, $0.newName) })
        print("Nuovi nomi: \(got.sorted { $0.key < $1.key }.map { "\($0.key) → \($0.value)" }.joined(separator: " | "))")
        let expected = ["Copia di fattura_enel 15.03.24 (1).PDF": "[Enel] 2024-03 Fattura.pdf",
                        "CONTRATTO AFFITTO.docx": "2023-01 Contratto affitto.docx",
                        "Screenshot 2024-03-15 at 10.32.15.png": "2024-03 Schermata.png",
                        "IMG_20240315_103215.jpg": "2024-03 Foto.jpg",
                        "Contratto affitto 2023-01.pdf": "2023-01 Contratto affitto.pdf",
                        "[Enel] Bolletta luce 2024-07 saldo.pdf": "[Enel] 2024-07 Bolletta luce saldo.pdf",
                        "[Enel] Bolletta luce 2024-07.pdf": "[Enel] 2024-07 Bolletta luce.pdf",
                        "Ginevra - CI Fronte": "2023-01 Ginevra - CI Fronte.jpg"]
        if got["appunti senza tipo"] != nil { fail("file senza estensione e di tipo sconosciuto non saltato") }
        for (k, v) in expected where got[k] != v { fail("\(k) → \(got[k] ?? "nil"), atteso \(v)") }
        var withDopo = c.files.first { $0.name == "CONTRATTO AFFITTO.docx" }!
        withDopo.dopo = "Saldo"
        if Renamer.compose(withDopo, style: .enteFirst) != "2023-01 Contratto affitto Saldo.docx" { fail("parola dopo la data (maiuscole come scritte)") }
        if got["uno.md"] == got["Uno (1).MD"] { fail("due file con lo stesso nome nuovo") }
        // Stesso nome nuovo: si numerano tutti, « 1» e « 2», non solo il secondo.
        let unos = Set([got["uno.md"] ?? "", got["Uno (1).MD"] ?? ""])
        if unos != ["2023-01 Uno 1.md", "2023-01 Uno 2.md"] { fail("numerazione dei nomi uguali: \(unos.sorted())") }
        let r = Renamer.apply(c.files.filter { !$0.unchanged }, operationID: UUID()) { _, _ in }
        if !r.failed.isEmpty { fail("non rinominati: \(r.failed.map { $0.reason })") }
        for e in r.moved where !fm.fileExists(atPath: e.trashPath) { fail("manca \(e.trashPath)") }
        // Rifacendo la proposta, i file già numerati restano come sono (niente « 1 1» o scambi).
        var again = Renamer.collect(root: root, recursive: true)
        Renamer.assignNames(&again.files, style: .enteFirst)
        for f in again.files where f.name.hasPrefix("2023-01 Uno") && !f.unchanged { fail("\(f.name) cambierebbe in \(f.newName)") }
        // Scambio: «X 2» deve diventare «X 1» e viceversa, senza « (2)».
        let swapDir = root.appendingPathComponent("scambio", isDirectory: true)
        try? fm.createDirectory(at: swapDir, withIntermediateDirectories: true)
        for (n, t) in [("a.txt", "A"), ("b.txt", "B")] {
            fm.createFile(atPath: swapDir.appendingPathComponent(n).path, contents: Data(t.utf8))
            try? fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: swapDir.appendingPathComponent(n).path)
        }
        var sw = Renamer.collect(root: swapDir, recursive: false)
        guard sw.files.count == 2 else { fail("scambio: file non raccolti (\(sw.files.count))") }
        sw.files[0].newName = "b.txt"; sw.files[1].newName = "a.txt"
        let swapped = Renamer.apply(sw.files, operationID: UUID()) { _, _ in }
        let after = Set((try? fm.contentsOfDirectory(atPath: swapDir.path)) ?? [])
        if !swapped.failed.isEmpty || after != ["a.txt", "b.txt"] { fail("scambio di nomi: \(after.sorted())") }
        let movedContent = try? String(contentsOf: swapDir.appendingPathComponent(sw.files[0].newName), encoding: .utf8)
        if movedContent != (sw.files[0].name == "a.txt" ? "A" : "B") { fail("scambio: contenuto sbagliato") }
        try? fm.removeItem(at: swapDir)
        // 1.10.4: come «Corso esercizi» (≈1.700 file in 3 cartelle, cartelle rinominate): deve finire in fretta.
        let corso = root.appendingPathComponent("Corso esercizi", isDirectory: true)
        for k in 0..<1_700 {
            let d = corso.appendingPathComponent("ESERCIZI \(k % 3)", isDirectory: true)
            if k < 3 { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
            let f = d.appendingPathComponent("esercizio \(k).gif")
            fm.createFile(atPath: f.path, contents: Data("GIF89a\(k)".utf8))
            try? fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: f.path)
        }
        let t0 = Date()
        var big = Renamer.collect(root: corso, recursive: true)
        let tCollect = Date().timeIntervalSince(t0)
        if big.files.count != 1_700 { fail("Corso esercizi: raccolti \(big.files.count) file su 1.700") }
        for i in big.files.indices { big.files[i].newName = "[IF] Esercizio \(i + 1).gif" }
        let t1 = Date()
        let bigR = Renamer.apply(big.files, operationID: UUID()) { _, _ in }
        let tApply = Date().timeIntervalSince(t1)
        if bigR.moved.count != 1_700 { fail("Corso esercizi: rinominati \(bigR.moved.count) su 1.700") }
        let dirs = (0..<3).map { (url: corso.appendingPathComponent("ESERCIZI \($0)", isDirectory: true), newName: "Esercizi \($0)") }
        let t2 = Date()
        let dirR = Renamer.applyFolders(dirs, operationID: UUID())
        let tDirs = Date().timeIntervalSince(t2)
        let t3 = Date()
        if dirR.moved.count != 3 { fail("Corso esercizi: cartelle rinominate \(dirR.moved.count) su 3") }
        MainActor.assumeIsolated {
            let saved = try? Data(contentsOf: CleanupLog.fileURL)
            let m = AppModel()
            m.log.append(contentsOf: bigR.moved)
            m.appendFolderRenames(dirR.moved)
            if saved != nil { try? saved!.write(to: CleanupLog.fileURL) } else { try? fm.removeItem(at: CleanupLog.fileURL) }
            if let e = m.log.first(where: { $0.category == "Rinomina" }), !fm.fileExists(atPath: e.trashPath) {
                fail("registro non segue le cartelle rinominate: \(e.trashPath)")
            }
        }
        let tLog = Date().timeIntervalSince(t3)
        let tBig = Date().timeIntervalSince(t0)
        print("Corso esercizi (1.700 file, 3 cartelle): \(String(format: "%.1f", tBig)) s — lettura \(String(format: "%.1f", tCollect)), rinomina \(String(format: "%.1f", tApply)), cartelle \(String(format: "%.1f", tDirs)), registro \(String(format: "%.1f", tLog))")
        if tBig > 60 { fail("Corso esercizi troppo lento: \(Int(tBig)) s") }
        try? fm.removeItem(at: corso)
        // «X» accanto a «X 2» (vecchia numerazione): il primo diventa «X 1», il secondo resta.
        let pairDir = root.appendingPathComponent("coppia", isDirectory: true)
        try? fm.createDirectory(at: pairDir, withIntermediateDirectories: true)
        for n in ["Nota 2023-01.md", "Nota 2023-01 2.md"] {
            fm.createFile(atPath: pairDir.appendingPathComponent(n).path, contents: Data(n.utf8))
            try? fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: pairDir.appendingPathComponent(n).path)
        }
        var pair = Renamer.collect(root: pairDir, recursive: false)
        Renamer.assignNames(&pair.files, style: .enteFirst)
        let pairNames = Dictionary(uniqueKeysWithValues: pair.files.map { ($0.name, $0.newName) })
        if pairNames["Nota 2023-01.md"] != "2023-01 Nota 1.md" || pairNames["Nota 2023-01 2.md"] != "2023-01 Nota 2.md" {
            fail("coppia X / X 2: \(pairNames)")
        }
        try? fm.removeItem(at: pairDir)
        for e in r.moved { if let err = Cleaner.restore(e) { fail("ripristino: \(err)") } }
        for n in names + ["Ginevra - CI Fronte"] where !fm.fileExists(atPath: root.appendingPathComponent(n).path) { fail("non ripristinato \(n)") }
        if Renamer.refusal(forRoot: Safety.home) == nil || Renamer.refusal(forRoot: URL(fileURLWithPath: "/Applications")) == nil
            || Renamer.refusal(forRoot: Safety.home.appendingPathComponent("Library/Mobile Documents")) == nil { fail("cartelle protette") }
        try? fm.removeItem(at: root)
        print("Rinomina ok: \(r.moved.count) file rinominati e ripristinati, nomi uguali numerati 1, 2, scambio ok")
    }

    /// Archivio unico: raccolta dalle tre cartelle, file simili, proposta v2, spostamento in Documenti e ripristino.
    static func archiveTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE archivio unico: \(t)"); exit(1) }
        guard Archive.similarityKey("Contratto (1).pdf") == Archive.similarityKey("Contratto.pdf"),
              Archive.similarityKey("CV_v2.pdf") == Archive.similarityKey("CV_finale.pdf"),
              Archive.similarityKey("Capitolo 1.pdf") != Archive.similarityKey("Capitolo 2.pdf") else { fail("chiave di somiglianza") }

        let dl = OrgFolder.downloads.url, desk = OrgFolder.desktop.url, docs = OrgFolder.documents.url
        for d in [dl, desk, docs] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        let old = Date().addingTimeInterval(-86_400)
        func make(_ u: URL, _ text: String) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.modificationDate: old], ofItemAtPath: u.path)
        }
        let a = dl.appendingPathComponent("pt-bolletta.pdf")
        let b = desk.appendingPathComponent("pt-bolletta (1).pdf")
        let logged = dl.appendingPathComponent("PTCasa/PTBollette/pt-luce.txt")
        let existingOld = docs.appendingPathComponent("PTCasa/PTBollette/pt-old.txt")
        let conflict = docs.appendingPathComponent("PTCasa/PTBollette/pt-luce.txt")
        let projFile = dl.appendingPathComponent("PT Progetto/fase 1/dati/a.txt")
        let bankFile = dl.appendingPathComponent("PT Banca & Finanza/estratto.txt")
        make(projFile, "progetto"); make(bankFile, "banca")
        make(a, "bolletta"); make(b, "bolletta copia"); make(logged, "luce"); make(existingOld, "vecchio"); make(conflict, "altra luce")
        let entry = LogEntry(operationID: UUID(), date: old, originalPath: dl.appendingPathComponent("pt-luce.txt").path,
                             trashPath: logged.path, size: 4, category: "Riordino")

        let c = Archive.collect(log: [entry])
        guard let fa = c.files.first(where: { $0.rel == "Download/pt-bolletta.pdf" }),
              let fb = c.files.first(where: { $0.rel == "Scrivania/pt-bolletta (1).pdf" }),
              let fl = c.files.first(where: { $0.rel == "Download/PTCasa/PTBollette/pt-luce.txt" }) else {
            fail("raccolta: \(c.files.map { $0.rel })")
        }
        guard let proj = c.dirs.first(where: { $0.rel == "Download/PT Progetto" }), !proj.splittable, proj.mode == .whole,
              let bank = c.dirs.first(where: { $0.rel == "Download/PT Banca & Finanza" }), bank.splittable, bank.mode == .split,
              let fp = c.files.first(where: { $0.url.lastPathComponent == "a.txt" && $0.dirID == proj.id }), fp.sub == "fase 1/dati",
              let fbank = c.files.first(where: { $0.dirID == bank.id }) else { fail("cartelle esistenti: \(c.dirs.map { $0.rel })") }
        guard fl.macro == "PTCasa", fl.mini == "PTBollette" else { fail("argomento precedente \(fl.macro)/\(fl.mini)") }
        guard Archive.existingTopics()["PTCasa"] == ["PTBollette"] else { fail("argomenti esistenti") }
        var groups = Archive.localSimilar(c.files)
        guard let lg = groups.first(where: { Set($0.members) == [fa.id, fb.id] }) else { fail("simili locali") }
        guard lg.keep == nil else { fail("simili con contenuto diverso: di norma vanno tenuti tutti") }
        do {
            let t = fm.temporaryDirectory.appendingPathComponent("pt-identici-\(UUID().uuidString)")
            try? fm.createDirectory(at: t, withIntermediateDirectories: true)
            let u1 = t.appendingPathComponent("contratto.pdf"), u2 = t.appendingPathComponent("contratto copia.pdf")
            try? "uguale".write(to: u1, atomically: true, encoding: .utf8)
            try? "uguale".write(to: u2, atomically: true, encoding: .utf8)
            let same = Archive.localSimilar([OrgFile(id: 1, url: u1, size: 6, modified: nil, kind: "PDF", macro: "X", mini: "Y"),
                                             OrgFile(id: 2, url: u2, size: 6, modified: nil, kind: "PDF", macro: "X", mini: "Y")])
            guard same.count == 1, same[0].keep != nil else { fail("copie identiche: andrebbe proposta una da tenere") }
            try? fm.removeItem(at: t)
            print("File simili: diversi → tienili tutti; identici → una da tenere")
        }
        print("Archivio unico: raccolti \(c.files.count) file, \(groups.count) gruppi simili")

        var files = c.files
        var dirs = c.dirs
        guard case .success(let inv) = ChatHandoff.export(files: files, folderChoice: .all, withExcerpt: false, similar: groups, dirs: dirs),
              let invText = try? String(contentsOf: inv, encoding: .utf8),
              invText.contains("archivio-unico"), invText.contains("Scrivania/pt-bolletta (1).pdf"),
              invText.contains("Download/PT Progetto"), !invText.contains("Download/PT Progetto/fase 1/dati/a.txt") else { fail("inventario v2") }
        let proposal = #"""
        {"versione":2,"cartella":"Tutte","assegnazioni":[
          {"percorso":"Download/pt-bolletta.pdf","macro":"ptcasa","mini":"ptbollette"},
          {"percorso":"Scrivania/pt-bolletta (1).pdf","macro":"PTCasa","mini":"PTBollette"},
          {"percorso":"Download/PTCasa/PTBollette/pt-luce.txt","macro":"PTCasa","mini":"PTBollette"},
          {"percorso":"Download/PT Banca & Finanza/estratto.txt","macro":"PTCasa","mini":"PTBanca"}],
         "cartelle":[{"percorso":"Download/PT Progetto","modo":"intera","macro":"ptcasa","mini":"PT Progetto"},
                     {"percorso":"Download/PT Banca & Finanza","modo":"smista","macro":"X","mini":"Y"}],
         "simili":[{"file":["Download/pt-bolletta.pdf","Scrivania/pt-bolletta (1).pdf"],"tieni":"Download/pt-bolletta.pdf","motivo":"Stessa bolletta"}]}
        """#
        try? proposal.write(to: ChatHandoff.proposalURL(.all), atomically: true, encoding: .utf8)
        guard case .success(let imp) = ChatHandoff.importProposal(from: ChatHandoff.proposalURL(.all), into: &files, similar: &groups, dirs: &dirs, folderChoice: .all),
              imp.applied == 4, imp.similarGroups == 1, imp.dirs == 2 else { fail("importazione v2") }
        guard let ia = files.first(where: { $0.id == fa.id }), ia.macro == "PTCasa", ia.mini == "PTBollette" else { fail("argomento non unito a quello esistente") }
        guard let g = groups.first(where: { $0.byClaude }), g.keep == fa.id else { fail("gruppo di Claude") }

        // Come fa l'app: prima nel Cestino i simili scartati, poi gli spostamenti.
        let discard = Set(g.members.filter { $0 != g.keep })
        let op = UUID()
        let trashed = Cleaner.run(files.filter { discard.contains($0.id) }.map { CleanupItem(url: $0.url, size: $0.size, category: .similar, reason: "") },
                                  operationID: op, progress: { _, _ in })
        guard dirs.first(where: { $0.id == proj.id })?.macro == "PTCasa" else { fail("cartella intera: argomento") }
        let toMove = files.filter { !discard.contains($0.id) && [fa.id, fl.id, fp.id, fbank.id].contains($0.id) }
            .map { Archive.effective($0, dirs: dirs) }
        let moved = Archive.apply(toMove, operationID: op, progress: { _, _ in })
        let dest = docs.appendingPathComponent("PTCasa/PTBollette")
        guard trashed.moved.count == 1, !fm.fileExists(atPath: b.path) else { fail("simile nel Cestino") }
        guard moved.moved.count == 4, moved.failed.isEmpty,
              fm.fileExists(atPath: docs.appendingPathComponent("PTCasa/PT Progetto/fase 1/dati/a.txt").path),
              fm.fileExists(atPath: docs.appendingPathComponent("PTCasa/PTBanca/estratto.txt").path),
              !fm.fileExists(atPath: dl.appendingPathComponent("PT Progetto").path),
              !fm.fileExists(atPath: dl.appendingPathComponent("PT Banca & Finanza").path),
              fm.fileExists(atPath: dest.appendingPathComponent("pt-bolletta.pdf").path),
              fm.fileExists(atPath: dest.appendingPathComponent("pt-luce (2).txt").path),
              (try? String(contentsOf: conflict, encoding: .utf8)) == "altra luce",
              fm.fileExists(atPath: existingOld.path) else { fail("spostamento in Documenti \(moved.failed.map { $0.reason })") }
        guard !fm.fileExists(atPath: dl.appendingPathComponent("PTCasa").path) else { fail("cartella vuota rimasta in Download") }
        // Un file fuori dalle tre cartelle va rifiutato.
        let outside = OrgFile(id: 99, url: Safety.home.appendingPathComponent("Library/Preferences/x.plist"), size: 1, modified: nil,
                              kind: "Altro", macro: "X", mini: "Y")
        guard Archive.refusalReason(outside) != nil else { fail("file fuori dalle cartelle accettato") }
        print("Archivio unico: spostati \(moved.moved.count), nel Cestino \(trashed.moved.count), conflitto rinominato")

        for e in (trashed.moved + moved.moved).reversed() {
            if let err = Cleaner.restore(e) { fail("ripristino \(e.name): \(err)") }
        }
        guard fm.fileExists(atPath: a.path), fm.fileExists(atPath: b.path), fm.fileExists(atPath: logged.path),
              fm.fileExists(atPath: projFile.path), fm.fileExists(atPath: bankFile.path) else { fail("ripristino incompleto") }
        for u in [a, b, dl.appendingPathComponent("PTCasa"), docs.appendingPathComponent("PTCasa"),
                  dl.appendingPathComponent("PT Progetto"), dl.appendingPathComponent("PT Banca & Finanza")] { try? fm.removeItem(at: u) }
        try? fm.removeItem(at: ChatHandoff.folder)
        print("Archivio unico e ripristino ok")
    }
}
