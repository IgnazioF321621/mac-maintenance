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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    diskCard
                    backupCard
                    batteryCard
                    updatesCard
                    uptimeCard
                    memoryCard
                }
            }
        }
        .onAppear {
            model.disk = DiskInfo.current()
            if !model.backupChecked { model.checkBackup() }
        }
    }

    private var header: some View {
        let issues = [diskLevel, backupLevel, batteryLevel, updatesLevel, uptimeLevel].filter { $0 != .good }.count
        return HStack(spacing: 16) {
            Image(systemName: issues == 0 ? "heart.fill" : "stethoscope")
                .font(.system(size: 34)).foregroundStyle(.white)
                .symbolEffect(.pulse)
            VStack(alignment: .leading, spacing: 4) {
                Text("Salute del Mac").font(.title2.bold()).foregroundStyle(.white)
                Text(issues == 0 ? "Tutto in ordine. 👍" : "\(issues) \(issues == 1 ? "cosa da guardare" : "cose da guardare"): le trovi in arancione qui sotto.")
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer()
            Text("macOS \(Health.macOSVersion)").font(.callout.bold()).foregroundStyle(.white.opacity(0.9))
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(
            colors: issues == 0 ? [Color(red: 0.18, green: 0.62, blue: 0.42), Color(red: 0.12, green: 0.50, blue: 0.55)]
                                : [Color(red: 0.90, green: 0.52, blue: 0.22), Color(red: 0.82, green: 0.36, blue: 0.36)],
            startPoint: .topLeading, endPoint: .bottomTrailing)))
    }

    enum Level { case good, warn, bad, unknown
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(level.color)
                    .frame(width: 30)
                Text(title).font(.headline)
                Spacer()
                Circle().fill(level.color).frame(width: 10, height: 10)
            }
            Text(value).font(.system(.title, design: .rounded).bold())
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            extra()
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(level.color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(level.color.opacity(0.35)))
    }
}
