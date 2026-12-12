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
        guard case .success(let imp) = ChatHandoff.importProposal(from: ChatHandoff.proposalURL(.downloads), into: &chatFiles, folderChoice: .downloads),
              imp.applied == 1, imp.unknown == ["sconosciuto.doc"], chatFiles[0].macro == "Lavoro",
              !chatFiles[0].mini.contains("/"), !chatFiles[0].mini.contains("..") else { print("ERRORE: importazione proposta \(chatFiles[0].mini)"); exit(1) }
        try? fm.removeItem(at: Safety.home.appendingPathComponent("PuliziaMac"))
        print("Scambio con Claude in chat ok (mini ripulito: \(chatFiles[0].mini))")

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
}
