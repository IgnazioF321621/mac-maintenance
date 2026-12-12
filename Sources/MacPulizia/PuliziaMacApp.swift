import SwiftUI

struct PuliziaMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Pulizia Mac") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, idealWidth: 1150, minHeight: 640, idealHeight: 780)
        }
        .defaultSize(width: 1150, height: 780)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
    }
}

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains("--ui-test") {
            MainActor.assumeIsolated { UITest.run() }
        } else if CommandLine.arguments.contains("--self-test") {
            SelfTest.run()
        } else {
            PuliziaMacApp.main()
        }
    }
}

/// Prova automatica usata da GitHub Actions: esegue l'analisi (sola lettura)
/// e stampa un riepilogo, senza aprire finestre.
enum SelfTest {
    static func run() {
        let scanner = Scanner(isCancelled: { false }, progress: { _, _ in })
        let r = scanner.run()
        print("Autotest Pulizia Mac")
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
}
