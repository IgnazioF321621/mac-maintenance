import Foundation
import AppKit
import SwiftUI

/// Aggiornamento dall'interno dell'app (1.8.4): scarica Neatnik.zip dall'ultima versione su GitHub,
/// controlla che sia davvero Neatnik e più nuova, mette la versione vecchia nel Cestino e riavvia.
/// Scaricata così (senza «quarantena»), la nuova versione si apre senza passare da «Apri comunque».
enum UpdateLogic {
    static let releaseAPI = URL(string: "https://api.github.com/repos/IgnazioF321621/mac-maintenance/releases/tags/ultima-versione")!
    static let zipURL = URL(string: "https://github.com/IgnazioF321621/mac-maintenance/releases/download/ultima-versione/Neatnik.zip")!

    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

    /// «1.8.10» è più nuova di «1.8.9».
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Il numero di versione dal titolo della release («Neatnik 1.8.4 – ultima versione»).
    static func version(fromReleaseJSON data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let text = [(obj["name"] as? String) ?? "", (obj["body"] as? String) ?? ""].joined(separator: " ")
        guard let r = text.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return String(text[r])
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    struct Failure: Error { let text: String }

    /// Scarica, estrae e controlla la nuova versione. Restituisce l'app pronta e la sua versione.
    static func download() async throws -> (URL, String) {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Neatnik-aggiornamento-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        var req = URLRequest(url: zipURL)
        req.setValue("Neatnik", forHTTPHeaderField: "User-Agent")
        // Rete lenta o GitHub che tarda a rispondere: attese più lunghe e fino a 3 tentativi (1.10.1).
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = true
        let session = URLSession(configuration: cfg)
        var got: (URL, URLResponse)?
        var lastError: Error?
        for attempt in 1...3 {
            do { got = try await session.download(for: req); break } catch {
                lastError = error
                if attempt < 3 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
            }
        }
        guard let got else { throw lastError ?? Failure(text: "Il download non è riuscito.") }
        let (tmp, resp) = got
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(text: "Il download non è riuscito.") }
        let zip = work.appendingPathComponent("Neatnik.zip")
        try fm.moveItem(at: tmp, to: zip)
        let out = work.appendingPathComponent("estratto", isDirectory: true)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path]) == 0 else { throw Failure(text: "Non riesco ad aprire lo zip scaricato.") }
        let app = out.appendingPathComponent("Neatnik.app", isDirectory: true)
        guard let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw Failure(text: "Il file scaricato non è Neatnik: non lo installo.")
        }
        let v = b.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Int(b.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        guard build > currentBuild else { throw Failure(text: "Hai già l'ultima versione.") }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw Failure(text: "La firma della nuova versione non è valida: non la installo.")
        }
        run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return (app, v)
    }

    /// Mette la versione in uso nel Cestino (si può recuperare) e al suo posto la nuova.
    static func install(_ newApp: URL) throws -> URL {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app" else { throw Failure(text: "Non trovo l'app in uso.") }
        if current.path.contains("/AppTranslocation/") {
            throw Failure(text: "macOS sta aprendo Neatnik da una copia temporanea. Sposta Neatnik nella cartella Applicazioni, riaprilo e riprova.")
        }
        var trashed: NSURL?
        do { try fm.trashItem(at: current, resultingItemURL: &trashed) } catch {
            throw Failure(text: "Non riesco a spostare la versione vecchia nel Cestino: \(error.localizedDescription)")
        }
        do {
            try fm.moveItem(at: newApp, to: current)
        } catch {
            if let t = trashed as URL? { try? fm.moveItem(at: t, to: current) }   // rimette com'era
            throw Failure(text: "Non riesco a installare la nuova versione: \(error.localizedDescription)")
        }
        return current
    }

    /// Riapre l'app appena installata e chiude questa.
    @MainActor
    static func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    enum State: Equatable { case idle, checking, upToDate, available(String), working, failed(String) }
    @Published var state: State = .idle
    /// Ogni quanto guardare da solo mentre l'app resta aperta.
    private static let every: TimeInterval = 15 * 60
    /// Tornando sull'app si ricontrolla subito, ma non più spesso di così (GitHub accetta 60 richieste l'ora).
    private static let minGap: TimeInterval = 3 * 60
    private var watching = false
    private var lastCheck = Date.distantPast
    private var checkNumber = 0
    /// Il motivo di un'installazione non riuscita resta visibile finché non si preme «Riprova».
    private var installFailed = false

    /// Controlla all'avvio, poi ogni 15 minuti e quando si torna su Neatnik: «Aggiorna» compare senza riaprire l'app.
    func startWatching() {
        guard !watching else { return }
        watching = true
        check(silent: true)
        let timer = Timer(timeInterval: Self.every, repeats: true) { _ in
            Task { @MainActor in Updater.shared.check(silent: true) }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Updater.shared.checkOnReturn() }
        }
    }

    private func checkOnReturn() {
        if Date().timeIntervalSince(lastCheck) >= Self.minGap { check(silent: true) }
    }

    /// Guarda su GitHub se c'è una versione più nuova (senza scaricare l'app).
    /// In silenzio non mostra né «Controllo…» né errori: cambia qualcosa solo se trova una novità.
    func check(silent: Bool) {
        if state == .working || state == .checking { return }
        if silent && installFailed { return }
        if !silent { installFailed = false; state = .checking }
        lastCheck = Date()
        checkNumber += 1
        let number = checkNumber
        Task {
            // Sempre la risposta fresca di GitHub, mai quella tenuta in memoria dal controllo di prima.
            var req = URLRequest(url: UpdateLogic.releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            req.setValue("Neatnik", forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let result = try? await URLSession.shared.data(for: req)
            // Nel frattempo è partito un altro controllo o l'installazione: questa risposta non serve più.
            guard number == checkNumber, state != .working else { return }
            var found: String?
            if let data = result?.0, (result?.1 as? HTTPURLResponse)?.statusCode == 200 {
                found = UpdateLogic.version(fromReleaseJSON: data)
            }
            let next = Self.next(after: state, found: found, current: UpdateLogic.currentVersion, silent: silent)
            if next != state { state = next }
        }
    }

    /// Cosa mostrare dopo un controllo (`found` = versione su GitHub, nil se il controllo non è riuscito).
    nonisolated static func next(after state: State, found: String?, current: String, silent: Bool) -> State {
        guard let found else {
            return silent ? state : .failed("Non riesco a controllare gli aggiornamenti: sei collegato a internet?")
        }
        if UpdateLogic.isNewer(found, than: current) { return .available(found) }
        if silent { return state == .upToDate ? .upToDate : .idle }
        return .upToDate
    }

    func install() {
        state = .working
        Task {
            do {
                let (app, _) = try await UpdateLogic.download()
                let installed = try UpdateLogic.install(app)
                UpdateLogic.relaunch(installed)
            } catch let f as UpdateLogic.Failure {
                installFailed = true
                state = .failed(f.text)
            } catch {
                installFailed = true
                state = .failed("Aggiornamento non riuscito: \(error.localizedDescription)")
            }
        }
    }
}

/// In fondo alla barra laterale, sotto il numero di versione.
struct UpdateFooter: View {
    @ObservedObject private var up = Updater.shared
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch up.state {
            case .available(let v):
                Button {
                    confirm = true
                } label: {
                    Label("Aggiorna alla \(v)", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            case .checking:
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Controllo…").font(.caption2) }
            case .working:
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Scarico e installo…").font(.caption2) }
            case .upToDate:
                Text("Hai l'ultima versione.").font(.caption2).foregroundStyle(.secondary)
                Button("Controlla di nuovo") { up.check(silent: false) }.buttonStyle(.link).font(.caption2)
            case .failed(let t):
                Text(t).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Riprova") { up.check(silent: false) }.buttonStyle(.link).font(.caption2)
            case .idle:
                Button("Cerca aggiornamenti") { up.check(silent: false) }.buttonStyle(.link).font(.caption2)
            }
        }
        .task { up.startWatching() }
        .confirmationDialog("Installare la nuova versione di Neatnik?", isPresented: $confirm) {
            Button("Aggiorna e riavvia") { up.install() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Neatnik scarica la nuova versione, mette quella attuale nel Cestino e si riapre da solo. Le tue impostazioni e la Cronologia restano.")
        }
    }
}
