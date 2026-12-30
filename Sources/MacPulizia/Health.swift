import Foundation
import SwiftUI
import IOKit
import IOKit.ps

/// Dati sulla salute del Mac. Tutto in sola lettura.
struct BatteryInfo {
    var percent: Int
    var charging: Bool
    var onAC: Bool
    var cycles: Int?
    var healthPercent: Int?
    var condition: String?
}

struct UpdateInfo {
    var checked: Date?
    var items: [String]
}

enum Health {
    static func battery() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            var info = BatteryInfo(percent: max > 0 ? cur * 100 / max : cur,
                                   charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                                   onAC: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
                                   condition: d["BatteryHealth"] as? String)
            // Cicli e capacità rispetto a quella originale (dal registro di sistema, sola lettura).
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                func prop(_ k: String) -> Int? {
                    IORegistryEntryCreateCFProperty(service, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
                }
                info.cycles = prop("CycleCount")
                if let design = prop("DesignCapacity"), design > 0,
                   let raw = prop("AppleRawMaxCapacity") ?? prop("NominalChargeCapacity") {
                    info.healthPercent = min(100, raw * 100 / design)
                }
            }
            return info
        }
        return nil
    }

    /// Aggiornamenti già trovati da macOS (lettura veloce, senza Internet).
    static func cachedUpdates() -> UpdateInfo {
        let url = URL(fileURLWithPath: "/Library/Preferences/com.apple.SoftwareUpdate.plist")
        let d = (NSDictionary(contentsOf: url) as? [String: Any]) ?? [:]
        let recs = (d["RecommendedUpdates"] as? [[String: Any]]) ?? []
        let names: [String] = recs.compactMap { rec in
            guard let n = rec["Display Name"] as? String else { return nil }
            if let v = rec["Display Version"] as? String, !n.contains(v) { return "\(n) \(v)" }
            return n
        }
        return UpdateInfo(checked: d["LastSuccessfulDate"] as? Date ?? d["LastFullSuccessfulDate"] as? Date, items: names)
    }

    /// Controlla ora gli aggiornamenti con lo strumento di macOS (serve Internet, può volerci un minuto).
    static func checkUpdates() -> UpdateInfo {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
        p.arguments = ["--list"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { return cachedUpdates() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let items = text.split(separator: "\n").compactMap { line -> String? in
            guard let r = line.range(of: "Title: ") else { return nil }
            return String(line[r.upperBound...]).components(separatedBy: ",").first
        }
        return UpdateInfo(checked: Date(), items: items)
    }

    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var uptimeDays: Int { Int(ProcessInfo.processInfo.systemUptime / 86_400) }
}

// MARK: - Vista

struct HealthView: View {
    @EnvironmentObject var model: AppModel
    @State private var battery: BatteryInfo? = Health.battery()
    @State private var updates = Health.cachedUpdates()
    @State private var checking = false

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                header
                // Prima quello che chiede attenzione, già aperto; il resto è una riga.
                ForEach(checks.sorted { $0.level.rank < $1.level.rank }) { $0.view }
            }
        }
        .onAppear {
            model.disk = DiskInfo.current()
            if !model.backupChecked { model.checkBackup() }
        }
    }

    private var header: some View {
        let levels = [diskLevel, backupLevel, batteryLevel, updatesLevel, uptimeLevel]
        let issues = levels.filter { $0 == .warn || $0 == .bad }.count
        let unknown = levels.filter { $0 == .unknown }.count
        return StepTitle(.health, issues == 0 ? "Il tuo Mac sta bene" : Fmt.count(issues, "cosa da guardare", "cose da guardare"),
                         issues == 0 ? (unknown > 0 ? "\(Fmt.count(unknown, "voce", "voci")) da qui non si può controllare." : "Clicca una voce per i dettagli.") : "Le trovi qui sotto, già aperte.") {
            Text("macOS \(Health.macOSVersion)").font(.callout).foregroundStyle(.secondary)
        }
    }

    private struct Check: Identifiable { let id: Int; let level: Level; let view: AnyView }
    private var checks: [Check] {
        [Check(id: 0, level: diskLevel, view: AnyView(diskCard)), Check(id: 1, level: backupLevel, view: AnyView(backupCard)),
         Check(id: 2, level: batteryLevel, view: AnyView(batteryCard)), Check(id: 3, level: updatesLevel, view: AnyView(updatesCard)),
         Check(id: 4, level: uptimeLevel, view: AnyView(uptimeCard)), Check(id: 5, level: .good, view: AnyView(memoryCard))]
    }

    enum Level { case good, warn, bad, unknown
        var rank: Int { switch self { case .bad: return 0; case .warn: return 1; case .unknown: return 2; case .good: return 3 } }
        var words: String { switch self { case .bad: return "da sistemare"; case .warn: return "da guardare"; case .unknown: return "non si sa"; case .good: return "va bene" } }
        var color: Color { switch self { case .good: return .green; case .warn: return .orange; case .bad: return .red; case .unknown: return .secondary } }
    }

    // MARK: Spazio

    private var diskLevel: Level {
        let d = model.disk
        guard d.total > 0 else { return .unknown }
        let free = Double(d.available) / Double(d.total)
        return free < 0.1 ? .bad : (free < 0.2 ? .warn : .good)
    }

    private var diskCard: some View {
        let d = model.disk
        let used = d.total > 0 ? Double(d.used) / Double(d.total) : 0
        return HealthCard(icon: "internaldrive.fill", title: "Spazio sul disco", level: diskLevel,
                          value: "\(Fmt.bytes(d.available)) liberi",
                          detail: "Su \(Fmt.bytes(d.total)). " + (diskLevel == .good ? "Spazio sufficiente." : "Sotto il 20% libero il Mac rallenta: usa Doppioni, File grandi e Comprimi.")) {
            ProgressView(value: used).tint(diskLevel.color)
        }
    }

    // MARK: Backup

    private var backupLevel: Level {
        guard model.backupChecked else { return .unknown }
        guard let d = model.lastBackup else { return .bad }
        let days = Date().timeIntervalSince(d) / 86_400
        return days > 14 ? .bad : (days > 3 ? .warn : .good)
    }

    private var backupCard: some View {
        HealthCard(icon: "clock.arrow.circlepath", title: "Ultimo backup di Time Machine", level: backupLevel,
                   value: model.lastBackup.map { $0.formatted(.relative(presentation: .named)) } ?? (model.backupChecked ? "Nessuno trovato" : "Controllo…"),
                   detail: model.lastBackup.map { "Il \($0.formatted(date: .long, time: .shortened))." + (backupLevel == .good ? "" : " Collega il disco del backup e lascia che Time Machine finisca.") }
                   ?? "Senza backup non c'è modo di recuperare un file perso. Collega un disco e attiva Time Machine.") {
            EmptyView()
        }
    }

    // MARK: Batteria

    private var batteryLevel: Level {
        guard let b = battery else { return .unknown }
        if let c = b.condition, c != "Good" { return .bad }
        if let h = b.healthPercent { return h < 80 ? .warn : .good }
        return .good
    }

    private var batteryCard: some View {
        let b = battery
        var detail = "Nessuna batteria trovata."
        if let b {
            var parts: [String] = []
            parts.append(b.charging ? "In carica." : (b.onAC ? "Collegato alla corrente." : "A batteria."))
            if let h = b.healthPercent { parts.append("Capacità massima \(h)% di quella originale.") }
            if let c = b.cycles { parts.append("\(c) cicli di ricarica (la batteria è pensata per 1000).") }
            if batteryLevel != .good { parts.append("Valuta la sostituzione in un centro Apple.") }
            detail = parts.joined(separator: " ")
        }
        return HealthCard(icon: b.map { $0.charging ? "battery.100.bolt" : "battery.75" } ?? "battery.0", title: "Batteria", level: batteryLevel,
                          value: b.map { "\($0.percent)%" } ?? "–", detail: detail) {
            if let b { ProgressView(value: Double(b.percent) / 100).tint(b.percent < 20 ? .red : .green) }
        }
    }

    // MARK: Aggiornamenti

    private var updatesLevel: Level { updates.items.isEmpty ? (updates.checked == nil ? .unknown : .good) : .warn }

    private var updatesCard: some View {
        HealthCard(icon: "arrow.down.circle.fill", title: "Aggiornamenti di macOS", level: updatesLevel,
                   value: updates.items.isEmpty ? (updates.checked == nil ? "Da controllare" : "Nessuno in attesa") : "\(updates.items.count) disponibili",
                   detail: (updates.items.isEmpty ? "" : updates.items.joined(separator: ", ") + ". ")
                   + (updates.checked.map { "Ultimo controllo: \($0.formatted(.relative(presentation: .named)))." } ?? "")) {
            HStack {
                Button(checking ? "Controllo in corso…" : "Controlla ora") {
                    checking = true
                    Task.detached {
                        let u = Health.checkUpdates()
                        await MainActor.run { updates = u; checking = false }
                    }
                }
                .disabled(checking)
                if checking { ProgressView().controlSize(.small) }
                if !updates.items.isEmpty {
                    Button("Apri Aggiornamento Software") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
                    }
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: Riavvio e memoria

    private var uptimeLevel: Level { Health.uptimeDays > 14 ? .warn : .good }

    private var uptimeCard: some View {
        let d = Health.uptimeDays
        return HealthCard(icon: "power", title: "Ultimo riavvio", level: uptimeLevel,
                          value: d == 0 ? "Oggi" : "\(d) giorni fa",
                          detail: uptimeLevel == .good ? "Bene: un riavvio ogni tanto libera memoria e chiude processi bloccati."
                                                       : "Riavvia il Mac: dopo settimane accesi, memoria e processi appesantiscono tutto.") { EmptyView() }
    }

    private var memoryCard: some View {
        HealthCard(icon: "memorychip", title: "Memoria", level: .good,
                   value: Fmt.bytes(Int64(ProcessInfo.processInfo.physicalMemory)),
                   detail: "Se il Mac è lento all'avvio, guarda la sezione «App all'avvio»: ogni app che parte da sola usa memoria.") { EmptyView() }
    }
}

struct HealthCard<Extra: View>: View {
    let icon: String
    let title: String
    let level: HealthView.Level
    let value: String
    let detail: String
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        let attention = level == .bad || level == .warn
        Fold(title, icon: icon, tint: level.color, detail: value, open: attention) {
            VStack(alignment: .leading, spacing: 10) {
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 380, alignment: .leading)
                extra()
            }
            .padding(.leading, 44)
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(attention ? level.color.opacity(0.45) : .clear))
        // Si riapre da solo quando un controllo finisce e trova qualcosa.
        .id(attention)
        .accessibilityHint(level.words)
    }
}
