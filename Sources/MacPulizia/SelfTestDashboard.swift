import Foundation

/// Dati di esempio della Panoramica, usati dall'autotest e dalle schermate di prova. Mai nell'app vera.
enum DashSample {
    static let gb: Int64 = 1_000_000_000
    static let now = Date(timeIntervalSince1970: 1_800_890_000)   // un lunedì di gennaio 2027
    static func day(_ n: Int) -> Date { now.addingTimeInterval(Double(-n) * 86_400) }
    static func g(_ v: Double) -> Int64 { Int64(v * 1e9) }
    static func file(_ path: String, _ size: Int64, _ age: Int) -> FileEntry {
        FileEntry(url: Safety.home.appendingPathComponent(path), size: size, modified: day(age))
    }

    static var history: [SpacePoint] {
        let v = [114, 113.6, 113.1, 112.6, 112, 111.4, 110.8, 118.4, 117.9, 117.2, 116.6, 116.2, 115.8, 115.3, 114.9, 123.1, 122.7,
                 122.2, 121.7, 121.2, 120.7, 120.2, 119.8, 128.2, 127.8, 127.4, 127.1, 126.8, 141.2, 141.9]
        return v.enumerated().map { SpacePoint(date: day(30 - $0.offset), free: g($0.element), total: g(494.4), loose: $0.offset == 23 ? 25 : nil) }
    }

    /// Molti dati: come un Mac in uso da un mese con Neatnik.
    static var full: DashInput {
        var r = ScanReport()
        r.date = day(1)
        r.homeFolders = [("Documenti", "Documents", 70.6), ("Filmati", "Movies", 41.5), ("Immagini", "Pictures", 33.1), ("Download", "Downloads", 14.8),
                         ("Musica", "Music", 3.2), ("Scrivania", "Desktop", 1.4)].map {
            SizedItem(name: $0.0, url: Safety.home.appendingPathComponent($0.1), size: g($0.2))
        }
        r.largeFiles = (0..<23).map { file(($0 < 15 ? "Documents/v\($0).mov" : "Movies/v\($0).mov"), 800_000_000, 500) }
            + (0..<10).map { file("Movies/nuovo\($0).mov", 900_000_000, 5) }
        r.duplicates = (0..<40).map { i in
            DuplicateGroup(size: 24_000_000, files: [file("Documents/7. PERSONALE/\(i).pdf", 24_000_000, 50), file("Downloads/\(i).pdf", 24_000_000, 40)])
        }
        r.caches = [SizedItem(name: "a", url: URL(fileURLWithPath: "/tmp/a"), size: g(7.1))]
        r.leftovers = [SizedItem(name: "b", url: URL(fileURLWithPath: "/tmp/b"), size: g(2.6))]
        r.apps = (0..<30).map { i in
            AppEntry(url: URL(fileURLWithPath: "/Applications/App\(i).app"), name: "App\(i)", bundleID: "it.prova.\(i)", version: "1",
                     size: g(1.94), lastUsed: i < 3 ? Date().addingTimeInterval(-300 * 86_400) : Date(), isApple: false, fromAppStore: false)
        }
        r.trashSize = g(0.4)
        var i = DashInput()
        i.now = now
        i.disk = DiskInfo(total: g(494.4), available: g(142.6))
        i.report = r
        i.history = history
        i.loose = 37
        i.backupChecked = true
        i.lastBackup = day(9)
        i.batteryPercent = 80
        i.updatesKnown = true
        i.uptimeDays = 3
        return i
    }

    /// Pochi dati: secondo giorno d'uso, quasi niente da togliere.
    static var few: DashInput {
        var i = full
        i.report?.largeFiles = []
        i.report?.duplicates = []
        i.report?.caches = []
        i.report?.leftovers = []
        let someApps = Array((i.report?.apps ?? []).suffix(5))
        i.report?.apps = someApps
        i.history = [SpacePoint(date: day(1), free: g(143.1), total: g(494.4))]
        i.loose = 2
        i.lastBackup = day(1)
        return i
    }

    /// Nessun dato: primo avvio.
    static var empty: DashInput {
        var i = DashInput()
        i.now = now
        i.disk = DiskInfo(total: g(494.4), available: g(142.6))
        i.uptimeDays = 1
        return i
    }

    /// Disco quasi pieno, molti avvisi insieme.
    static var tight: DashInput {
        var i = full
        i.disk = DiskInfo(total: g(494.4), available: g(31.2))
        i.report?.homeFolders[0].size = g(140)
        i.report?.homeFolders[1].size = g(96)
        i.report?.trashSize = g(12)
        i.lastBackup = nil
        i.updates = ["macOS 27.3", "Safari 27.3"]
        i.uptimeDays = 31
        i.batteryWorn = true
        return i
    }
}

extension SelfTest {
    /// La Panoramica: confronti, suggerimenti e scaffale, senza interfaccia.
    static func dashTest() {
        func check(_ ok: Bool, _ m: String) { if !ok { print("ERRORE Panoramica: \(m)"); exit(1) } }
        let s = DashState(DashSample.full)
        check(s.comparison?.days == 7 && s.comparison?.label == "rispetto a lunedì scorso", "confronto \(String(describing: s.comparison))")
        check(Dash.signed(s.delta ?? 0) == "+14,4 GB", "differenza \(Dash.signed(s.delta ?? 0))")
        check(s.tips.first?.kind == .large && s.highlight?.kind == .large, "primo suggerimento \(s.tips.map(\.kind))")
        check(s.tips.contains { $0.kind == .loose && $0.why.hasPrefix("12 in più rispetto a lunedì scorso") }, "file sparsi \(s.tips.map(\.why))")
        for (name, i) in [("pieno", DashSample.full), ("pochi", DashSample.few), ("vuoto", DashSample.empty), ("stretto", DashSample.tight)] {
            let t = DashState(i)
            let sum = t.parts.reduce(0) { $0 + $1.bytes } + (t.highlight?.bytes ?? 0)
            check(abs(sum - i.disk.used) < 100, "\(name): i libri sommano \(sum), occupati \(i.disk.used)")
            check(t.parts.allSatisfy { $0.bytes >= 0 } && Set(t.parts.map(\.name)).count == t.parts.count, "\(name): libri sbagliati")
            check(t.tips.allSatisfy { !$0.why.isEmpty && !$0.button.isEmpty }, "\(name): suggerimento senza perché")
        }
        check(s.parts.first { $0.name == "Documenti" }?.bytes == DashSample.g(58.6), "il libro giallo va tolto da Documenti")
        // Senza analisi e senza storia non si inventa nulla.
        let e = DashState(DashSample.empty)
        check(e.tips.isEmpty && e.comparison == nil && e.recoverable == 0 && e.parts.map(\.name) == ["Occupato"], "primo avvio")
        check(DashState(DashSample.few).comparison?.label == "rispetto a ieri", "confronto con ieri")
        check(DashState(DashSample.tight).margin < 0 && DashState(DashSample.tight).tips.first?.kind.isSpace == true, "disco pieno")
        // Rimanda torna da solo, ignora no.
        var i = DashSample.full
        i.hidden.until["large"] = DashSample.now.addingTimeInterval(3 * 86_400)
        i.hidden.ignored = ["loose"]
        check(!DashState(i).tips.contains { $0.kind == .large || $0.kind == .loose } && DashState(i).hiddenCount == 2, "rimanda e ignora")
        i.now = DashSample.now.addingTimeInterval(4 * 86_400)
        check(DashState(i).tips.contains { $0.kind == .large } && !DashState(i).tips.contains { $0.kind == .loose }, "dopo tre giorni")
        // Un valore al giorno, e i file sparsi già contati restano.
        var h = SpaceHistory.merged([], adding: SpacePoint(date: DashSample.now, free: 1, total: 9, loose: 4))
        h = SpaceHistory.merged(h, adding: SpacePoint(date: DashSample.now.addingTimeInterval(60), free: 2, total: 9))
        check(h.count == 1 && h[0].free == 2 && h[0].loose == 4, "un punto al giorno")
        // L'analisi si salva e si rilegge uguale.
        let r = DashSample.full.report!
        guard let d = try? JSONEncoder().encode(r), let back = try? JSONDecoder().decode(ScanReport.self, from: d) else { check(false, "salvataggio"); return }
        check(back.largeFiles.count == r.largeFiles.count && back.duplicates.count == 40 && back.largeFiles[0].url == r.largeFiles[0].url, "rilettura")
        // Mandando un file nel Cestino, la sua cartella cala e il Cestino cresce.
        var m = r
        m.remove([r.largeFiles[0].url])
        check(m.homeFolders[0].size == r.homeFolders[0].size - 800_000_000 && m.trashSize == r.trashSize! + 800_000_000, "Cestino")
        print("Panoramica OK: \(s.tips.count) suggerimenti, \(s.parts.count) gruppi di libri")
    }
}
