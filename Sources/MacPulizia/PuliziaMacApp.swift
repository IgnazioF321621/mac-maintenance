import SwiftUI

struct PuliziaMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Pulizia Mac") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowToolbarStyle(.unified)
    }
}

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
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
        print("OK")
    }
}
