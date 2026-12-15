import Foundation
import SwiftUI
import AppKit

/// Un programma che macOS avvia da solo (agente o servizio di avvio).
struct StartupItem: Identifiable {
    var id: String { plist.path }
    let plist: URL
    let label: String
    let program: String
    let owner: String
    let appURL: URL?
    let keepAlive: Bool
    let runAtLoad: Bool
    let interval: Int?
    let missing: Bool
    /// Solo quelli nella Libreria dell'utente si possono disattivare senza password.
    let userLevel: Bool
    let daemon: Bool

    var impact: (text: String, level: Int) {
        if missing { return ("Residuo: il programma non c'è più", 2) }
        if keepAlive { return ("Sempre in funzione", 2) }
        if runAtLoad { return ("Parte all'accensione", 1) }
        if interval != nil { return ("Si attiva ogni tanto", 0) }
        return ("Su richiesta", 0)
    }
}

enum Startup {
    static var userAgents: URL { Safety.home.appendingPathComponent("Library/LaunchAgents", isDirectory: true) }
    static let globalFolders = [URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]

    static func scan() -> [StartupItem] {
        var out: [StartupItem] = []
        let fm = FileManager.default
        for (dir, user) in [(userAgents, true)] + globalFolders.map({ ($0, false) }) {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "plist" {
                guard let d = NSDictionary(contentsOf: f) as? [String: Any] else { continue }
                let label = d["Label"] as? String ?? f.deletingPathExtension().lastPathComponent
                if label.hasPrefix("com.apple.") { continue }
                let prog = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first ?? ""
                let keep: Bool = (d["KeepAlive"] as? Bool) ?? (d["KeepAlive"] is [String: Any])
                var app: URL?
                if let r = prog.range(of: ".app/") { app = URL(fileURLWithPath: String(prog[..<r.lowerBound]) + ".app") }
                let missing = !prog.isEmpty && prog.hasPrefix("/") && !fm.fileExists(atPath: prog)
                out.append(StartupItem(plist: f, label: label, program: prog, owner: owner(label: label, app: app),
                                       appURL: app, keepAlive: keep, runAtLoad: d["RunAtLoad"] as? Bool ?? false,
                                       interval: d["StartInterval"] as? Int, missing: missing, userLevel: user,
                                       daemon: dir.lastPathComponent == "LaunchDaemons"))
            }
        }
        return out.sorted { a, b in
            if a.impact.level != b.impact.level { return a.impact.level > b.impact.level }
            return a.owner.localizedCaseInsensitiveCompare(b.owner) == .orderedAscending
        }
    }

    /// Nome leggibile: l'app se c'è, altrimenti l'azienda dall'etichetta (com.google.keystone → Google).
    static func owner(label: String, app: URL?) -> String {
        if let app { return app.deletingPathExtension().lastPathComponent }
        let parts = label.split(separator: ".")
        if parts.count >= 2, ["com", "org", "net", "io", "de", "it", "us", "co"].contains(String(parts[0])) {
            let p = String(parts[1])
            return p.prefix(1).uppercased() + p.dropFirst()
        }
        return label
    }

    /// Disattiva un elemento dell'utente: il file di avvio va nel Cestino (annotato, si ripristina da Cronologia)
    /// e il programma viene fermato. Rifiuta tutto il resto.
    static func disable(_ item: StartupItem, operationID: UUID) -> Result<LogEntry, HandoffError> {
        let std = item.plist.standardizedFileURL
        guard item.userLevel, std.deletingLastPathComponent().path == userAgents.standardizedFileURL.path,
              std.pathExtension == "plist", !item.label.hasPrefix("com.apple.") else {
            return .failure(HandoffError("Questo elemento si disattiva solo da Impostazioni di Sistema."))
        }
        // Ferma il programma adesso (se non riesce, si ferma comunque al prossimo riavvio).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(getuid())", std.path]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        try? p.run(); p.waitUntilExit()
        let size = (try? std.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
        var trashed: NSURL?
        do {
            try FileManager.default.trashItem(at: std, resultingItemURL: &trashed)
        } catch {
            return .failure(HandoffError(error.localizedDescription))
        }
        return .success(LogEntry(operationID: operationID, date: Date(), originalPath: std.path,
                                 trashPath: (trashed as URL?)?.path ?? "", size: Int64(size), category: "Avvio"))
    }

    static let loginItemsSettings = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
}

// MARK: - Vista

struct StartupView: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [StartupItem] = []
    @State private var loaded = false
    @State private var message: String?
    @State private var confirm: StartupItem?

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 12) {
                header
                InfoBox(icon: "info.circle",
                        text: "Questi programmi partono da soli e restano in funzione in sottofondo. Quelli in arancione pesano di più. «Disattiva» li ferma e mette il loro file di avvio nel Cestino: si rimettono da «Cronologia e ripristino». Quelli di sistema o di tutti gli utenti si gestiscono da Impostazioni di Sistema (serve la password). Le app che si aprono all'accesso (Elementi di login) si tolgono da lì con il tasto «–».")
                HStack {
                    Button {
                        NSWorkspace.shared.open(Startup.loginItemsSettings)
                    } label: { Label("Apri Elementi di login", systemImage: "gearshape") }
                    Button { reload() } label: { Label("Aggiorna", systemImage: "arrow.clockwise") }
                }
                if let message { InfoBox(icon: "checkmark.circle", text: message, tint: message.contains("Non") ? .orange : .green) }
            }
            .padding(.bottom, 10)
            if loaded && items.isEmpty {
                Text("Nessun programma di altre aziende parte da solo. 👍").foregroundStyle(.secondary).padding(.top, 8)
            }
            ForEach(items) { item in
                row(item)
                RowDivider()
            }
        }
        .onAppear { if !loaded { reload() } }
        .alert("Disattivare \(confirm?.owner ?? "")?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Annulla", role: .cancel) { confirm = nil }
            Button("Disattiva") { if let c = confirm { disable(c) }; confirm = nil }
        } message: {
            Text("Il programma si ferma e non partirà più da solo. L'app principale continua a funzionare quando la apri tu. Si rimette da «Cronologia e ripristino».")
        }
    }

    private var header: some View {
        let heavy = items.filter { $0.impact.level == 2 }.count
        return HStack(spacing: 16) {
            Image(systemName: "power.circle.fill").font(.system(size: 34)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 4) {
                Text("App all'avvio").font(.title2.bold()).foregroundStyle(.white)
                Text(loaded ? "\(items.count) programmi partono da soli" + (heavy > 0 ? ", \(heavy) sempre attivi o residui" : "") : "Cerco…")
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer()
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(
            colors: [Color(red: 0.42, green: 0.34, blue: 0.78), Color(red: 0.25, green: 0.45, blue: 0.80)],
            startPoint: .topLeading, endPoint: .bottomTrailing)))
    }

    private func row(_ item: StartupItem) -> some View {
        let impact = item.impact
        let color: Color = impact.level == 2 ? .orange : (impact.level == 1 ? .yellow : .secondary)
        return HStack(spacing: 12) {
            Group {
                if let app = item.appURL, FileManager.default.fileExists(atPath: app.path) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                } else {
                    Image(systemName: item.missing ? "questionmark.app.dashed" : "gearshape.2").resizable().scaledToFit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.owner).font(.headline)
                    Text(impact.text).font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(color.opacity(0.18)))
                        .foregroundStyle(impact.level == 0 ? Color.secondary : Color.primary)
                }
                Text(item.label + (item.daemon ? " · servizio di sistema" : (item.userLevel ? "" : " · per tutti gli utenti")))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if item.userLevel {
                Button("Disattiva") { confirm = item }.controlSize(.small)
            } else {
                Button("Impostazioni") { NSWorkspace.shared.open(Startup.loginItemsSettings) }
                    .controlSize(.small)
                    .help("Richiede la password: si disattiva da Impostazioni > Generali > Elementi di login")
            }
            RevealButton(url: item.plist)
        }
        .padding(.vertical, 6)
    }

    private func reload() {
        Task.detached {
            let list = Startup.scan()
            await MainActor.run { items = list; loaded = true }
        }
    }

    private func disable(_ item: StartupItem) {
        switch Startup.disable(item, operationID: UUID()) {
        case .success(let entry):
            model.log.append(entry)
            CleanupLog.save(model.log)
            message = "\(item.owner) non partirà più da solo. Per rimetterlo: «Cronologia e ripristino»."
            withAnimation { items.removeAll { $0.id == item.id } }
        case .failure(let e):
            message = "Non riuscito: \(e.text)"
        }
    }
}
