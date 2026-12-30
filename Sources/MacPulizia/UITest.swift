import SwiftUI
import AppKit

/// Prova automatica dell'interfaccia (usata da GitHub Actions): mostra le
/// schermate con tantissimi doppioni finti e le fa ridisegnare più volte.
@MainActor
enum UITest {
    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        print("«Riduci movimento» su questo Mac: \(Motion.reduced)")
        Motion.forced = CommandLine.arguments.contains("--reduce")
        if CommandLine.arguments.contains("--dark") { app.appearance = NSAppearance(named: .darkAqua) }

        let model = AppModel()
        var report = ScanReport()
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("finto")
        var groups: [DuplicateGroup] = []
        for g in 0..<300 {
            let files = (0..<(g == 0 ? 400 : 6)).map { i in
                FileEntry(url: base.appendingPathComponent("backup\(i)/gruppo\(g)/workout_sets.json"),
                          size: 600_000, modified: Date().addingTimeInterval(Double(-i) * 3600))
            }
            groups.append(DuplicateGroup(size: 600_000, files: files))
        }
        report.duplicates = groups
        report.largeFiles = (0..<500).map { FileEntry(url: base.appendingPathComponent("grande\($0).mov"), size: 200_000_000, modified: nil) }
        // App vere del Mac di prova, con i loro file collegati.
        let scanner = Scanner(isCancelled: { false }, progress: { _, _ in })
        let real = scanner.run()
        report.apps = real.apps
        report.caches = real.caches
        report.leftovers = real.leftovers
        report.homeFolders = real.homeFolders
        print("App trovate: \(real.apps.count), con file collegati: \(real.apps.filter { !$0.related.isEmpty }.count)")
        model.report = report

        // Riordino: proposta finta con molti file.
        model.organizer.files = (0..<300).map { i in
            OrgFile(id: i, url: base.appendingPathComponent("documento\(i).pdf"), size: 120_000, modified: Date(),
                    kind: "Documenti", macro: ["Lavoro", "Casa", "Finanze", "Da smistare"][i % 4],
                    mini: "Argomento \(i % 7)")
        }
        for i in model.organizer.files.indices {
            model.organizer.files[i].rel = ["Download", "Scrivania", "Documenti"][i % 3] + "/documento\(i).pdf"
        }
        model.organizer.similar = (0..<12).map { g in
            SimilarGroup(id: g, members: [g * 3, g * 3 + 1, g * 3 + 2], keep: g % 4 == 0 ? nil : g * 3,
                         reason: g % 2 == 0 ? "Stesso nome, con numeri o parole di versione diverse" : "Due versioni del CV", byClaude: g % 2 == 1)
        }
        model.organizer.dirs = ["Banca & Finanza", "Dati ChatGPT", "eSpring - Lab21", "Spese & Fatture", "Archivio enorme"].enumerated().map { i, n in
            OrgDir(id: i, url: base.appendingPathComponent(n), rel: "Download/" + n, fileCount: 10 + i * 40, size: Int64(i + 1) * 3_000_000,
                   subdirs: [], samples: [], splittable: i % 3 == 0, tooBig: i == 4, mode: i % 3 == 0 ? .split : .whole,
                   macro: "Tecnologia e AI", mini: n, include: i != 4, byClaude: i == 1)
        }
        model.organizer.folder = .all
        // Organizza 1.1: regole, spostamenti a mano, nomi nuovi, selezione, cartelle nuove.
        model.organizer.rules = [
            OrgRule(contiene: "Enegan", tipo: "Documenti", macro: "7. PERSONALE", mini: "Bollette casa", ente: "Enegan", descrizione: "Luce"),
            OrgRule(contiene: "estratto, BAPR", macro: "4. FINANZA E FISCO", mini: "Banca", attiva: false),
        ]
        for i in stride(from: 0, to: 60, by: 5) {
            model.organizer.files[i].rule = "Enegan"
            model.organizer.files[i].newName = "[Enegan] Luce 2024-\(String(format: "%02d", i % 12 + 1)) Fattura.pdf"
        }
        for i in stride(from: 2, to: 40, by: 7) { model.organizer.files[i].manual = true }
        model.organizer.selection = [3, 4, 8]
        model.organizer.diskTopics = ["1. INBOX": [], "2. ARCHIVIO": ["2023", "2024"], "7. PERSONALE": ["IGNA", "MAMMA", "Bollette casa"],
                                      "4. FINANZA E FISCO": ["Banca", "Tasse"]]
        model.organizer.extraTopics = ["8. TECNOLOGIA": ["Manuali"]]
        model.organizer.skippedRecent = 4
        model.organizer.phase = .ready
        model.organizer.hasKey = true

        // Comprimi: molti file finti di ogni tipo.
        let comp = model.compressor
        comp.candidates = (0..<400).map { i in
            let kind = CompKind.allCases[i % 4]
            let ext = ["mov", "jpg", "tiff", "wav"][i % 4]
            return CompCandidate(url: base.appendingPathComponent("Filmati/file \(i).\(ext)"), kind: kind,
                                 size: Int64(50_000_000 + i * 1_000), estimated: 22_000_000,
                                 detail: "H.264 · 1920×1080 · 12 min · 18,0 → 9,0 Mbit/s", modified: Date())
        }
        comp.skipped = (0..<60).map { CompSkipped(url: base.appendingPathComponent("iphone\($0).mov"), size: 80_000_000, reason: "È già in HEVC: non c'è nulla da guadagnare") }
        comp.selected = Set(comp.candidates.prefix(30).map { $0.url })
        let finishedComp = CompressModel()
        finishedComp.candidates = Array(comp.candidates.prefix(5))
        finishedComp.summary = CompressModel.Summary(done: 3, saved: 1_200_000_000, failed: [("vecchio.mov", "Il file è cambiato dopo la ricerca")])
        finishedComp.phase = .ready
        let workingComp = CompressModel()
        workingComp.phase = .compressing
        workingComp.fraction = 0.62
        workingComp.progressText = "3 di 12 · Vacanze.mov"
        comp.phase = .ready

        // Rinomina: molti file finti.
        let rn = model.renamer
        rn.files = (0..<400).map { fakeRen($0, base: base) }
        rn.refreshNames()
        rn.phase = .ready
        rn.skipped = 12
        rn.cloudOnly = (1...5).map { base.appendingPathComponent("Ginevra - CI Retro \($0)") }

        // Foto: libreria finta (la prova non apre quella vera).
        var fakePhotos = PhotoScanResult()
        fakePhotos.items = (0..<3000).map { i in
            var p = PhotoItem(id: "finta-\(i)", name: "IMG_\(1000 + i).HEIC", date: Date().addingTimeInterval(Double(i - 3000) * 3600), bytes: 2_500_000)
            p.isVideo = i % 40 == 0
            p.screenshot = !p.isVideo && i % 9 == 0
            p.document = !p.isVideo && !p.screenshot && i % 11 == 0
            p.duration = p.isVideo ? 75 : 0
            p.seen = i % 13 != 0
            p.sharpness = p.seen ? Double(i % 500) : nil
            p.favorite = i % 17 == 0
            return p
        }
        model.photos.show(fakePhotos)
        let videoModel = PhotosModel()
        videoModel.show(fakePhotos)
        videoModel.category = .videos
        videoModel.select(Array(fakePhotos.items.prefix(30)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        model.photos.setGroups((0..<200).map { g in PhotoGroup(items: Array(fakePhotos.items[(g * 5)..<(g * 5 + 4)])) })

        // Mail: posta finta (la prova non apre né l'app Mail né la posta vera).
        let fakeMail = MailModel(demo: true)
        let shops = ["info@enel.it", "news@negozio.it", "conto@banca.it", "amico@example.com", "ordini@amazon.it"]
        var letters: [MailMsg] = []
        for i in 0..<3000 {
            let from: String = i % 7 == 0 ? "persona\(i)@example.com" : shops[i % 5]
            let weight: Int64 = i % 50 == 0 ? 8_000_000 : 40_000
            let day = Date().addingTimeInterval(-Double(i) * 40_000)
            letters.append(MailMsg(id: Int64(i), account: i % 3 == 0 ? "B" : "A", box: "INBOX", kind: .inbox, address: from,
                                   name: "Mittente \(i % 5)", subject: "Oggetto di prova \(i)", date: day, size: weight,
                                   read: i % 4 != 0, flagged: false, bulk: i % 5 == 1, places: ["INBOX"]))
        }
        let letterBoxes = [MailBox(id: 1, account: "A", path: "INBOX"), MailBox(id: 2, account: "A", path: "4. FINANZA E FISCO/Banche")]
        fakeMail.show(accounts: [MailAccount(id: "A", name: "iCloud", addresses: ["io@icloud.com"]), MailAccount(id: "B", name: "Gmail genitori")],
                      content: MailIndex.Content(messages: letters, boxes: letterBoxes))
        fakeMail.choose("A")
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let posta = MailIndex.Content(messages: letters, boxes: letterBoxes), conti = [MailAccount(id: "A", name: "iCloud", addresses: ["io@icloud.com"]), MailAccount(id: "B", name: "Mamma")]
        func scena(_ set: (MailModel) -> Void) -> MailModel {
            let m = MailModel(demo: true)
            m.show(accounts: conti, content: posta)
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            set(m)
            return m
        }
        let mailScenes: [(String, AnyView)] = [
            ("Mail - inizio", AnyView(MailView(mail: MailModel(demo: true)))),
            ("Mail - tutte", AnyView(MailView(mail: scena { _ in }))),
            ("Mail - al lavoro", AnyView(MailView(mail: scena { $0.pretend(moving: (340, 1240)) }))),
            ("Mail - aspetta", AnyView(MailView(mail: scena { $0.pretend(moving: (650, 1240), waiting: true) }))),
            ("Mail - finito", AnyView(MailView(mail: scena { $0.pretend(outcome: MailModel.Outcome(moved: 1240, folders: 48, copies: 35)) }))),
            ("Mail - problema", AnyView(MailView(mail: scena { $0.pretend(error: "L'app Mail è ferma da un po'.") }))),
            ("Mail - opzioni", AnyView(MailView(mail: scena { $0.choose("A") }, options: true))),
        ]
        guard fakeMail.toMove > 0 else { print("ERRORE: nessuna proposta per la posta finta"); exit(1) }

        let views: [(String, AnyView)] = [
            ("Rinomina", AnyView(RenameView(ren: model.renamer, asking: false))),
            ("Rinomina - Claude", AnyView(RenameView(ren: model.renamer))),
            ("Rinomina - inizio", AnyView(RenameView(ren: RenameModel()))),
            ("Organizza - inizio", AnyView(OrganizeView(org: OrganizerModel()))),
            ("Organizza - Claude", AnyView(OrganizeView(org: model.organizer))),
            ("Organizza - aperta", AnyView(OrganizeView(org: model.organizer, asking: false, opened: ["Finanze"]))),
            ("Doppioni - elenco", AnyView(DuplicatesView(listing: true))),
            ("Cache - aperta", AnyView(CachesView(open: .caches))),
            ("Comprimi - inizio", AnyView(CompressView(comp: CompressModel()))),
            ("Comprimi - finito", AnyView(CompressView(comp: finishedComp))),
            ("Comprimi - al lavoro", AnyView(CompressView(comp: workingComp))),
            ("Icone cartelle - aspetto", AnyView(FolderIconsView(styling: true, folders: [base]))),
            ("Foto - inizio", AnyView(PhotosView(photos: PhotosModel()))),
            ("Stile dei nomi", AnyView(NamingSetupView(model: model, page: .names, firstRun: true, onClose: {}))),
            ("Cartelle di partenza", AnyView(NamingSetupView(model: model, page: .folders, firstRun: true, onClose: {}))),
            ("Impostazioni, formati", AnyView(NamingSetupView(model: model, page: .names, firstRun: false, onClose: {}))),
            ("Formato Rinomina", AnyView(SectionNamesView(model: model, section: .rename, onClose: {}))),
            ("Formato Organizza", AnyView(SectionNamesView(model: model, section: .organize, onClose: {}))),
            ("Formato Converti", AnyView(SectionNamesView(model: model, section: .convert, onClose: {}))),
            ("Converti", AnyView(ConvertView(conv: model.converter))),
            ("Salute del Mac", AnyView(HealthView())),
            ("App all'avvio", AnyView(StartupView())),
            ("Icone cartelle", AnyView(FolderIconsView())),
            ("Organizza", AnyView(OrganizeView(org: model.organizer, asking: false))),
            ("Organizza - scegli cartella", AnyView(DestinationPicker(org: model.organizer, title: "Dove vanno questi 3 file?", onPick: { _, _ in }))),
            ("Organizza - regola", AnyView(RuleEditor(org: model.organizer, rule: model.organizer.rules[0], isNew: false))),
            ("Comprimi", AnyView(CompressView(comp: model.compressor))),
            ("Doppioni", AnyView(DuplicatesView())),
            ("File grandi", AnyView(LargeFilesView())),
            ("Panoramica", AnyView(OverviewView())),
            ("App", AnyView(AppsView())),
            ("Cache e residui", AnyView(CachesView())),
            ("Cronologia", AnyView(HistoryView())),
            ("Sicurezza", AnyView(SafetyView())),
            ("Foto", AnyView(PhotosView(photos: model.photos))),
            ("Foto - video", AnyView(PhotosView(photos: videoModel))),
            ("Foto - elimina", AnyView(PhotoDeleteSheet(photos: videoModel) {})),
            ("Mail", AnyView(MailView(mail: fakeMail))),
            ("Feedback", AnyView(FeedbackSheet(section: "Mail", reason: .idea, text: "Vorrei le sezioni più compatte") {})),
            ("Finestra principale", AnyView(ContentView())),
        ]
        for (name, view) in views + mailScenes {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: view.environmentObject(model))
            window.orderFront(nil)
            for step in 0..<6 {
                switch step {
                case 1:
                    model.selectAllCopies()
                    if let a = model.report?.apps.first(where: { !$0.isApple }) { model.setSelected(a.url, true) }
                case 2: model.selected.removeAll()
                case 3: model.selectAllCopies()
                // Con --small la misura più stretta che una sezione può avere (finestra minima meno la barra laterale).
                case 4: window.setContentSize(CommandLine.arguments.contains("--small") && !name.hasPrefix("Finestra") ? NSSize(width: 720, height: 600) : NSSize(width: 1000, height: 700))
                case 5: model.selected.removeAll()
                default: break
                }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            snapshot(window, name: name)
            if window.frame.height > 1200 || window.frame.width > 1600 {
                print("ERRORE: la finestra \(name) è cresciuta a \(Int(window.frame.width))×\(Int(window.frame.height))")
                exit(1)
            }
            print("UI ok: \(name)")
            window.orderOut(nil)
        }

        // Riordino animato: anteprima a metà e alla fine.
        let org = model.organizer
        let show = MoveShow(mode: .preview, toMove: Array(org.included.prefix(80)), toTrash: Array(org.toTrash.prefix(6)),
                            unified: true, sourceName: "Tutte", byClaude: true)
        let showWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        showWindow.contentView = NSHostingView(rootView: MoveShowView(show: show, onApply: {}, onClose: {}))
        showWindow.orderFront(nil)
        show.runPreview()
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        snapshot(showWindow, name: "Riordino animato")
        show.fast = true
        let deadline = Date().addingTimeInterval(30)
        while !show.finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        snapshot(showWindow, name: "Riordino animato fine")
        let landed = show.dests.reduce(0) { $0 + $1.count }
        guard show.finished, landed == show.total else {
            print("ERRORE: animazione del riordino incompleta (\(landed) di \(show.total), finita: \(show.finished))")
            exit(1)
        }
        if showWindow.frame.height > 1200 || showWindow.frame.width > 1600 {
            print("ERRORE: la finestra del riordino animato è cresciuta"); exit(1)
        }
        showWindow.orderOut(nil)
        print("UI ok: Riordino animato (\(show.total) file, \(show.dests.count) cartelle)")

        // Tanti file e tante cartelle: le cartelle in più vanno in «Altre cartelle», le icone volano comunque.
        if let sample = org.included.first {
            let many: [OrgFile] = (0..<1500).map { i in
                var f = sample
                f.id = 100_000 + i
                f.macro = "Argomento \(i % 35)"
                f.mini = "Sotto \(i % 4)"
                return f
            }
            let big = MoveShow(mode: .preview, toMove: many, toTrash: [], unified: true, sourceName: "Tutte", byClaude: true)
            showWindow.contentView = NSHostingView(rootView: MoveShowView(show: big, onApply: {}, onClose: {}))
            showWindow.orderFront(nil)
            big.runPreview()
            var maxFlying = 0
            let until = Date().addingTimeInterval(3)
            while Date() < until {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                maxFlying = max(maxFlying, big.flights.count)
            }
            snapshot(showWindow, name: "Riordino animato con tante cartelle")
            if big.dests.count > MoveShow.maxTiles { print("ERRORE: troppe caselle (\(big.dests.count))"); exit(1) }
            if Motion.reduced {
                if maxFlying > 0 { print("ERRORE: con «Riduci movimento» volano \(maxFlying) icone"); exit(1) }
            } else if maxFlying < 3 { print("ERRORE: con tanti file non vola nessuna icona (\(maxFlying))"); exit(1) }
            big.fast = true
            let end = Date().addingTimeInterval(60)
            while !big.finished && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            let got = big.dests.reduce(0) { $0 + $1.count }
            guard big.finished, got == big.total else { print("ERRORE: tante cartelle, incompleta (\(got) di \(big.total))"); exit(1) }
            showWindow.orderOut(nil)
            print("UI ok: Riordino animato con \(big.total) file e 35 argomenti → \(big.dests.count) caselle, fino a \(maxFlying) icone in volo")
        }

        // Finestra di revisione con tutte le copie selezionate.
        model.selectAllCopies()
        let sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        sheetWindow.contentView = NSHostingView(rootView: ReviewSheet().environmentObject(model))
        sheetWindow.orderFront(nil)
        for _ in 0..<4 {
            sheetWindow.contentView?.layoutSubtreeIfNeeded()
            sheetWindow.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        print("UI ok: Revisione (\(model.selected.count) elementi)")

        // Anteprima della compressione con due video veri (su macOS 27 il VideoPlayer di SwiftUI chiudeva l'app).
        let clip = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("anteprima-prova.mov")
        try? FileManager.default.removeItem(at: clip)
        SelfTest.waitFor { await SelfTest.makeVideo(clip) }
        let cand = CompCandidate(url: clip, kind: .video, size: 10_000_000, estimated: 5_000_000, detail: "H.264", modified: nil)
        var state = CompressModel.PreviewState(candidate: cand)
        state.output = clip
        state.outputSize = 5_000_000
        let previewWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 620),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        previewWindow.contentView = NSHostingView(rootView: CompressPreviewSheet(state: state, close: {}))
        previewWindow.orderFront(nil)
        for _ in 0..<4 {
            previewWindow.contentView?.layoutSubtreeIfNeeded()
            previewWindow.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        snapshot(previewWindow, name: "Anteprima compressione")
        previewWindow.orderOut(nil)
        try? FileManager.default.removeItem(at: clip)
        print("UI ok: Anteprima compressione")
        print("UI OK")
    }

    /// Solo la Panoramica: molti dati, pochi, nessuno e disco quasi pieno, in finestra grande, normale e piccola.
    static func dashboard() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let cases: [(String, DashInput)] = [("molti", DashSample.full), ("pochi", DashSample.few), ("vuota", DashSample.empty), ("piena", DashSample.tight)]
        let sizes: [(String, CGFloat, CGFloat)] = [("grande", 1512, 900), ("normale", 1150, 780), ("piccola", 960, 640)]
        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for (what, input) in cases {
                for (size, w, h) in sizes {
                    let model = AppModel()
                    model.log = []
                    model.report = input.report
                    let window = FreeWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                          styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
                    window.contentView = NSHostingView(rootView: ContentView(demo: input).environmentObject(model))
                    window.setContentSize(NSSize(width: w, height: h))
                    window.makeKeyAndOrderFront(nil)
                    let start = Date()
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    let ms = Int(Date().timeIntervalSince(start) * 1000)
                    RunLoop.main.run(until: Date().addingTimeInterval(1.2))
                    let name = "Dash \(what) \(size)\(dark ? " scura" : "")"
                    snapshot(window, name: name)
                    if window.frame.height > h + 80 || window.frame.width > w + 40 {
                        print("ERRORE: \(name) è cresciuta a \(Int(window.frame.width))×\(Int(window.frame.height))"); exit(1)
                    }
                    print("UI ok: \(name), prima apertura \(ms) ms")
                    window.orderOut(nil)
                }
            }
        }
        print("DASH OK")
    }

    static func fakeRen(_ i: Int, base: URL) -> RenFile {
        let k = i % 3
        let names: [String] = ["scan000\(i).pdf", "IMG_\(4000 + i).jpg", "fattura enel \(i).pdf"]
        let rels: [String] = [names[0], "Bollette/" + names[1], names[2]]
        let sources: [String] = ["dal nome", "dalla foto", "dal PDF"]
        let descs: [String] = ["Documento", "Foto", "Bolletta luce"]
        let date = Date(timeIntervalSince1970: 1_772_000_000 + Double(i) * 86_400)
        var f = RenFile(id: i, url: base.appendingPathComponent(names[k]), rel: rels[k], size: 100_000,
                        kind: "Documenti", date: date, dateSource: sources[k], desc: descs[k])
        f.ente = k == 2 ? "Enel" : ""
        f.byClaude = i % 5 == 0
        if i % 11 == 0 { f.addedExt = "jpg" }
        f.include = i % 7 != 0
        return f
    }

    /// Salva un'immagine della finestra (per controllare l'aspetto).
    static func snapshot(_ window: NSWindow, name: String) {
        // In primo piano, così i pulsanti principali hanno il loro colore.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Lo sfondo della finestra: senza, le schermate scure hanno il testo chiaro sul vuoto.
        if let g = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = g
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/screens")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suffix = CommandLine.arguments.contains("--dark") ? "_scuro" : ""
        let file = dir.appendingPathComponent(name.replacingOccurrences(of: " ", with: "_") + suffix + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
    }
}

/// Finestra di prova che può essere più grande dello schermo (quelli di GitHub sono piccoli).
private final class FreeWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
