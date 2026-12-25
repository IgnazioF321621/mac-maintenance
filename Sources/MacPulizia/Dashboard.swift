import Foundation

// Panoramica «Lo scaffale» (1.13): i calcoli, senza interfaccia, così si possono provare da soli.
// Regola: solo dati veri. Quello che non si sa resta nil e la schermata lo dice.

// MARK: Spazio libero nel tempo

/// Lo spazio libero in un certo giorno.
struct SpacePoint: Codable, Equatable {
    var date: Date
    var free: Int64
    var total: Int64
    /// File sparsi in Download e Scrivania quel giorno (nil = non contati).
    var loose: Int? = nil
}

struct SpaceComparison: Equatable {
    var days: Int
    var point: SpacePoint
    /// «rispetto a lunedì scorso», «rispetto a ieri», «rispetto a 12 giorni fa».
    var label: String
}

enum SpaceHistory {
    static let maxDays = 400

    /// Un punto al giorno: durante la giornata resta l'ultimo valore.
    static func merged(_ points: [SpacePoint], adding p: SpacePoint, calendar: Calendar = .current) -> [SpacePoint] {
        var out = points.sorted { $0.date < $1.date }
        var p = p
        if let i = out.lastIndex(where: { calendar.isDate($0.date, inSameDayAs: p.date) }) {
            if p.loose == nil { p.loose = out[i].loose }
            out[i] = p
        } else {
            out.append(p)
            out.sort { $0.date < $1.date }
        }
        return Array(out.suffix(maxDays))
    }

    /// Il giorno con cui confrontarsi: una settimana fa, o il più vicino che c'è. nil = oggi è il primo giorno.
    static func comparison(_ points: [SpacePoint], now: Date, calendar: Calendar = .current,
                           where ok: (SpacePoint) -> Bool = { _ in true }) -> SpaceComparison? {
        let today = calendar.startOfDay(for: now)
        func age(_ p: SpacePoint) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: p.date), to: today).day ?? 0
        }
        let past = points.filter { age($0) >= 1 && ok($0) }.sorted { $0.date < $1.date }
        guard let p = past.last(where: { age($0) >= 7 }) ?? past.first else { return nil }
        let d = age(p)
        let label: String
        switch d {
        case 1: label = "rispetto a ieri"
        case 7:
            let names = ["domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato"]
            let w = calendar.component(.weekday, from: p.date)
            label = "rispetto a \(names[w - 1]) \(w == 1 ? "scorsa" : "scorso")"
        default: label = "rispetto a \(d) giorni fa"
        }
        return SpaceComparison(days: d, point: p, label: label)
    }

    static func recent(_ points: [SpacePoint], days: Int, now: Date) -> [SpacePoint] {
        points.filter { $0.date <= now && $0.date >= now.addingTimeInterval(-Double(days) * 86_400) }
    }
}

// MARK: Testi

enum Dash {
    /// 20% libero: la stessa soglia della pagina «Salute del Mac».
    static let minimumFree = 0.2

    /// «142,6», «GB». Sotto 1 GB in MB, sopra 1000 GB in TB.
    static func split(_ bytes: Int64) -> (String, String) {
        let b = Double(abs(bytes))
        func f(_ v: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",")
        }
        if b >= 999_950_000_000 { return (f(b / 1e12, 2), "TB") }
        if b >= 999_500_000 { return (f(b / 1e9, 1), "GB") }
        return (f(b / 1e6, 0), "MB")
    }
    static func size(_ bytes: Int64) -> String { let s = split(bytes); return "\(s.0) \(s.1)" }
    static func signed(_ bytes: Int64) -> String { (bytes < 0 ? "−" : "+") + size(bytes) }

    static func ago(_ days: Int) -> String { days <= 0 ? "oggi" : (days == 1 ? "ieri" : "\(days) giorni fa") }
}

// MARK: Suggerimenti

enum DashKind: String, CaseIterable, Codable {
    case large, duplicates, caches, apps, installers, trash, loose, backup, scan, updates, restart, battery

    /// Quelli che liberano spazio: possono diventare il libro giallo.
    var isSpace: Bool {
        switch self {
        case .large, .duplicates, .caches, .apps, .installers, .trash: return true
        default: return false
        }
    }
}

struct DashTip: Identifiable, Equatable {
    var id: DashKind { kind }
    let kind: DashKind
    let title: String
    let why: String
    let button: String
    var bytes: Int64 = 0
    let score: Double
    /// Scritta sul dorso del libro giallo.
    var spine: String = ""
}

/// Rimandati e ignorati.
struct DashHidden: Codable, Equatable {
    var until: [String: Date] = [:]
    var ignored: Set<String> = []
    static let postponeDays = 3

    func hides(_ k: DashKind, now: Date) -> Bool {
        ignored.contains(k.rawValue) || (until[k.rawValue].map { $0 > now } ?? false)
    }
    func count(now: Date) -> Int { DashKind.allCases.filter { hides($0, now: now) }.count }
}

struct DashInput {
    var now = Date()
    var disk = DiskInfo(total: 0, available: 0)
    var report: ScanReport?
    var history: [SpacePoint] = []
    var loose: Int?
    var backupChecked = false
    var lastBackup: Date?
    var batteryPercent: Int?
    var batteryWorn = false
    var updates: [String] = []
    var updatesKnown = false
    var uptimeDays = 0
    var hidden = DashHidden()
}

/// Un pezzo dello scaffale.
struct ShelfPart: Identifiable, Equatable {
    var id: String { name }
    let name: String
    var bytes: Int64
    /// Cartella da mostrare nel Finder (nil = nessuna).
    var url: URL?
    var isApps = false
}

struct DashState {
    var disk = DiskInfo(total: 0, available: 0)
    var comparison: SpaceComparison?
    var trend: [SpacePoint] = []
    var parts: [ShelfPart] = []
    var tips: [DashTip] = []
    var highlight: DashTip?
    var recoverable: Int64 = 0
    var hiddenCount = 0
    /// Cosa è a posto, fra batteria, aggiornamenti e riavvio.
    var fine: [String] = []
    var scanDate: Date?
    var now = Date()

    var free: Int64 { disk.available }
    var minimum: Int64 { Int64(Double(disk.total) * Dash.minimumFree) }
    var margin: Int64 { free - minimum }
    var delta: Int64? { comparison.map { free - $0.point.free } }

    init() {}

    init(_ i: DashInput) {
        now = i.now
        disk = i.disk
        let today = SpacePoint(date: i.now, free: i.disk.available, total: i.disk.total, loose: i.loose)
        let all = i.disk.total > 0 ? SpaceHistory.merged(i.history, adding: today) : i.history
        comparison = SpaceHistory.comparison(all, now: i.now)
        trend = SpaceHistory.recent(all, days: 30, now: i.now)
        scanDate = i.report?.date
        if let r = i.report { recoverable = Self.spaceBytes(r).values.reduce(0, +) }
        let every = Self.allTips(i, history: all)
        tips = every.filter { !i.hidden.hides($0.kind, now: i.now) }
        // Si contano solo i suggerimenti nascosti che ora si vedrebbero.
        hiddenCount = every.count - tips.count
        highlight = tips.first { $0.kind.isSpace }
        parts = Self.shelf(i, highlight: highlight)
        if i.batteryPercent != nil && !i.batteryWorn { fine.append("batteria") }
        if i.updatesKnown && i.updates.isEmpty { fine.append("aggiornamenti") }
        if i.uptimeDays <= 14 { fine.append("riavvio") }
    }

    /// «Batteria, aggiornamenti e riavvio sono a posto»
    var fineText: String? {
        guard let first = fine.first else { return nil }
        let t = fine.count == 1 ? first : fine.dropLast().joined(separator: ", ") + " e " + fine.last!
        return t.prefix(1).uppercased() + t.dropFirst() + (fine == ["batteria"] || fine == ["riavvio"] ? ": a posto" : " sono a posto")
    }

    // MARK: Regole dei suggerimenti

    /// Quanto si può recuperare, per tipo. I file grandi che sono anche copie non si contano due volte.
    static func spaceBytes(_ r: ScanReport) -> [DashKind: Int64] {
        let old = Set(r.oldLargeFiles.map(\.url))
        let installers = Set(r.installers.map(\.url))
        var dup: Int64 = 0
        for g in r.duplicates {
            let keep = g.suggestedKeep
            dup += g.files.reduce(0) { $0 + ($1.url != keep && !old.contains($1.url) && !installers.contains($1.url) ? g.size : 0) }
        }
        return [.large: r.oldLargeFiles.reduce(0) { $0 + (installers.contains($1.url) ? 0 : $1.size) },
                .duplicates: dup, .installers: r.installersTotal,
                .caches: r.cachesTotal + r.leftoversTotal, .apps: r.unusedAppsTotal]
    }

    private static func allTips(_ i: DashInput, history: [SpacePoint]) -> [DashTip] {
        var out: [DashTip] = []
        let gb = 1_000_000_000.0
        let low = i.disk.total > 0 && Double(i.disk.available) < Double(i.disk.total) * Dash.minimumFree
        // Sotto il minimo consigliato lo spazio passa davanti a tutto.
        func spaceScore(_ b: Int64, weight: Double = 1) -> Double { 40 + min(40, Double(b) / gb * weight) + (low ? 40 : 0) }

        if let r = i.report {
            let sum = spaceBytes(r).values.reduce(0, +)
            func share(_ b: Int64) -> String {
                guard sum > b, b > 0 else { return "È tutto lo spazio recuperabile trovato." }
                let p = Int((Double(b) / Double(sum) * 100).rounded())
                return "È il \(max(1, p))% dei \(Dash.size(sum)) recuperabili."
            }
            let n = r.oldLargeFiles.count
            if r.oldLargeTotal >= 200_000_000 {
                out.append(DashTip(kind: .large, title: n == 1 ? "Rivedi un file grande fermo da un anno" : "Rivedi \(n) file grandi fermi da un anno",
                                   why: "\(share(r.oldLargeTotal)) Li controlli uno per uno e scegli tu quali mandare nel Cestino.",
                                   button: n == 1 ? "Rivedi il file" : "Rivedi i \(n) file", bytes: r.oldLargeTotal,
                                   score: spaceScore(r.oldLargeTotal), spine: "Fermi da un anno"))
            }
            let d = r.duplicatesReclaimable, copies = r.duplicates.reduce(0) { $0 + $1.files.count - 1 }
            if d >= 100_000_000 {
                out.append(DashTip(kind: .duplicates, title: copies == 1 ? "Togli una copia identica" : "Togli \(copies) copie identiche",
                                   why: "\(share(d)) Di ogni file resta sempre una copia.",
                                   button: "Vedi i doppioni", bytes: d, score: spaceScore(d), spine: "Copie identiche"))
            }
            let c = r.cachesTotal + r.leftoversTotal
            if c >= 1_000_000_000 {
                // Le cache si riformano: valgono la metà di un file tolto per sempre.
                out.append(DashTip(kind: .caches, title: "Rivedi cache e residui di app",
                                   why: "\(share(c)) Sono dati temporanei e cartelle di app che sembrano tolte.",
                                   button: "Vedi cache e residui", bytes: c, score: spaceScore(c, weight: 0.5), spine: "Cache e residui"))
            }
            let a = r.unusedApps
            if r.unusedAppsTotal >= 300_000_000 {
                out.append(DashTip(kind: .apps, title: a.count == 1 ? "Rivedi un'app che non usi" : "Rivedi \(a.count) app che non usi",
                                   why: "\(share(r.unusedAppsTotal)) \(a.count == 1 ? "Non la apri" : "Non le apri") da più di sei mesi.",
                                   button: a.count == 1 ? "Vedi l'app" : "Vedi le app", bytes: r.unusedAppsTotal,
                                   score: spaceScore(r.unusedAppsTotal), spine: "App ferme"))
            }
            let s = r.installers.count
            if r.installersTotal >= 200_000_000 {
                out.append(DashTip(kind: .installers, title: s == 1 ? "Togli un file di installazione" : "Togli \(s) file di installazione",
                                   why: "\(share(r.installersTotal)) Di solito non servono più dopo aver installato l'app.",
                                   button: "Vedi i file", bytes: r.installersTotal, score: spaceScore(r.installersTotal), spine: "Installazioni"))
            }
            if let t = r.trashSize, t >= 1_000_000_000 {
                out.append(DashTip(kind: .trash, title: "Controlla e svuota il Cestino",
                                   why: "Quello che togli libera spazio solo quando svuoti il Cestino. Dopo non si torna indietro.",
                                   button: "Apri il Cestino", bytes: t, score: spaceScore(t, weight: 0.7), spine: "Cestino"))
            }
            let age = days(r.date, i.now)
            if age > 14 {
                out.append(DashTip(kind: .scan, title: "Rifai l'analisi", why: "L'ultima è di \(age) giorni fa: i numeri potrebbero non essere più giusti.",
                                   button: "Rifai l'analisi", score: 50 + min(30, Double(age) / 3)))
            }
        }
        if let l = i.loose, l >= 10 {
            var why = "Sono in Download e Scrivania, fuori dalle tue cartelle."
            if let c = SpaceHistory.comparison(history, now: i.now, where: { $0.loose != nil }), let before = c.point.loose {
                let diff = l - before
                why = diff == 0 ? "Quanti erano \(c.days == 1 ? "ieri" : "\(c.days) giorni fa"), tra Download e Scrivania."
                    : "\(abs(diff)) in \(diff > 0 ? "più" : "meno") \(c.label), tra Download e Scrivania."
            }
            out.append(DashTip(kind: .loose, title: "Metti a posto \(l) file sparsi", why: why, button: "Organizza", score: 30 + min(30, Double(l) / 2)))
        }
        if i.backupChecked {
            if let b = i.lastBackup {
                let d = days(b, i.now)
                if d > 3 {
                    out.append(DashTip(kind: .backup, title: "Fai il backup", why: "L'ultimo è di \(d) giorni fa, l'obiettivo è ogni 3.",
                                       button: "Apri Time Machine", score: d > 14 ? 75 : 45 + Double(d)))
                }
            } else {
                out.append(DashTip(kind: .backup, title: "Controlla il backup",
                                   why: "Non trovo backup di Time Machine. Se li fai su un disco esterno, collegalo.",
                                   button: "Apri Time Machine", score: 55))
            }
        }
        if !i.updates.isEmpty {
            out.append(DashTip(kind: .updates, title: i.updates.count == 1 ? "Installa un aggiornamento" : "Installa \(i.updates.count) aggiornamenti",
                               why: i.updates.prefix(2).joined(separator: ", ") + (i.updates.count > 2 ? " e altri" : "") + ".",
                               button: "Apri Aggiornamenti", score: 42))
        }
        if i.uptimeDays > 14 {
            out.append(DashTip(kind: .restart, title: "Riavvia il Mac", why: "È acceso da \(i.uptimeDays) giorni, meglio non superare i 14.",
                               button: "Vedi Salute", score: 36))
        }
        if i.batteryWorn {
            out.append(DashTip(kind: .battery, title: "Fai controllare la batteria", why: "Tiene meno dell'80% della carica di quando era nuova, o macOS segnala un problema.",
                               button: "Vedi Salute", score: 38))
        }
        return out.sorted { $0.score != $1.score ? $0.score > $1.score : $0.kind.rawValue < $1.kind.rawValue }
    }

    private static func days(_ a: Date, _ b: Date) -> Int {
        let c = Calendar.current
        return max(0, c.dateComponents([.day], from: c.startOfDay(for: a), to: c.startOfDay(for: b)).day ?? 0)
    }

    // MARK: Lo scaffale

    /// I libri, dal gruppo «sistema» ai più grandi. Il libro giallo (`highlight`) è tolto dalla sua cartella,
    /// così ogni GB compare una volta sola e la somma è sempre lo spazio occupato.
    static func shelf(_ i: DashInput, highlight: DashTip?) -> [ShelfPart] {
        let used = i.disk.used
        guard used > 0 else { return [] }
        let yellow = min(highlight?.bytes ?? 0, used)
        guard let r = i.report else { return [ShelfPart(name: "Occupato", bytes: used)] }

        var folders = r.homeFolders.map { ShelfPart(name: $0.name, bytes: $0.size, url: $0.url) }
        var apps = r.apps.reduce(0) { $0 + $1.size }
        // Quello che è nel libro giallo si toglie da dove sta.
        func take(_ url: URL, _ size: Int64) {
            let path = url.path
            if let k = folders.indices.filter({ path.hasPrefix((folders[$0].url?.path ?? "//") + "/") })
                .max(by: { (folders[$0].url?.path.count ?? 0) < (folders[$1].url?.path.count ?? 0) }) {
                folders[k].bytes = max(0, folders[k].bytes - size)
            }
        }
        switch highlight?.kind {
        case .large: r.oldLargeFiles.forEach { take($0.url, $0.size) }
        case .installers: r.installers.forEach { take($0.url, $0.size) }
        case .duplicates:
            for g in r.duplicates {
                let keep = g.suggestedKeep
                g.files.forEach { if $0.url != keep { take($0.url, $0.size) } }
            }
        case .apps: apps = max(0, apps - r.unusedApps.reduce(0) { $0 + $1.size })
        default: break   // cache e Cestino stanno già in «Sistema e altro»
        }

        var list = folders
        if apps > 0 { list.append(ShelfPart(name: "App", bytes: apps, isApps: true)) }
        list = list.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        // Le cartelle piccole finiscono in «Sistema e altro», per non avere dorsi sottili come un filo.
        let floor = Int64(Double(max(i.disk.total, 1)) * 0.012)
        var shown = Array(list.prefix(6).filter { $0.bytes >= floor })
        let room = used - yellow
        let sum = shown.reduce(0) { $0 + $1.bytes }
        if sum > room {
            // Misure prese in momenti diversi: si riducono in proporzione, mai più del disco.
            shown = shown.map { var p = $0; p.bytes = Int64(Double(p.bytes) / Double(sum) * Double(room)); return p }
        }
        let system = room - shown.reduce(0) { $0 + $1.bytes }
        if system > 0 { shown.insert(ShelfPart(name: "Sistema e altro", bytes: system), at: 0) }
        return shown
    }
}
