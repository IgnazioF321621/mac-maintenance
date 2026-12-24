import Foundation
import SwiftUI
import AppKit

/// Legge il contenuto delle cartelle senza nascondere gli errori (1.12.1).
/// Prima una cartella che macOS non lasciava leggere sembrava vuota: ora l'app dice quale e perché.
enum FolderReader {
    struct Failure { let url: URL; let error: Error }

    private static let lock = NSLock()
    private static var failures: [Failure] = []

    static func list(_ dir: URL, keys: [URLResourceKey]) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        } catch {
            record(dir, error)
            return []
        }
    }

    static func record(_ url: URL, _ error: Error) {
        lock.lock(); defer { lock.unlock() }
        if failures.count < 1000 { failures.append(Failure(url: url, error: error)) }
    }

    /// Gli errori raccolti finora (e l'elenco riparte da zero).
    static func drain() -> [Failure] {
        lock.lock(); defer { lock.unlock() }
        let f = failures
        failures = []
        return f
    }

    /// Una cartella fatta solo di sottocartelle: senza guardarci dentro sembrerebbe vuota.
    static func onlySubfolders(_ dir: URL) -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return !items.isEmpty && items.allSatisfy { FileDrop.isFolder($0) }
    }

    /// Il codice di errore del sistema, cercato anche dentro l'errore di Foundation.
    static func posixCode(_ error: Error) -> Int32? {
        var e: NSError? = error as NSError
        while let x = e {
            if x.domain == NSPOSIXErrorDomain { return Int32(x.code) }
            e = x.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    /// macOS nega l'accesso per la privacy (non per i permessi del disco).
    static func isPrivacy(_ error: Error) -> Bool { posixCode(error) == EPERM }

    /// Perché non si legge, e cosa fare.
    static func reason(_ error: Error, external: Bool) -> String {
        switch posixCode(error) {
        case EPERM:
            return "macOS non dà a Neatnik il permesso di leggere. Apri Impostazioni di Sistema › Privacy e sicurezza › "
                + (external ? "File e cartelle › Neatnik e attiva «Volumi rimovibili», oppure " : "")
                + "attiva Neatnik in «Accesso completo al disco». Poi chiudi e riapri Neatnik."
        case EACCES:
            return external
                ? "appartiene a un altro utente o a un altro Mac. Nel Finder fai clic destro sul disco › Ottieni informazioni e in fondo, sotto «Condivisione e permessi», spunta «Ignora proprietà su questo volume»."
                : "il tuo utente non ha i permessi per leggerla."
        case EIO, ENXIO, ENODEV:
            return "il disco ha dato un errore di lettura. Scollegalo e ricollegalo; se si ripete, controllalo con Utility Disco › S.O.S."
        default:
            return error.localizedDescription
        }
    }

    static func text(_ list: [Failure]) -> String? {
        guard let first = list.first else { return nil }
        let external = ExternalDisk.isExternal(first.url.path)
        let what = list.count == 1 ? "Non riesco a leggere «\(Fmt.shortPath(first.url))»"
                                   : "Non riesco a leggere \(list.count) cartelle (per esempio «\(Fmt.shortPath(first.url))»)"
        return what + ": " + reason(first.error, external: external)
    }
}

/// L'avviso in cima a ogni sezione quando qualcosa non si legge.
@MainActor
final class ReadIssues: ObservableObject {
    static let shared = ReadIssues()
    @Published var text: String?
    @Published var privacy = false

    func show(_ t: String, privacy: Bool) { text = t; self.privacy = privacy }

    /// Alla fine di una ricerca: mostra gli errori di lettura, se ce ne sono stati.
    func publish() {
        let list = FolderReader.drain()
        text = FolderReader.text(list)
        privacy = list.first.map { FolderReader.isPrivacy($0.error) } ?? false
    }
}

struct ReadIssueBanner: View {
    @ObservedObject private var issues = ReadIssues.shared

    var body: some View {
        if let t = issues.text {
            VStack(alignment: .leading, spacing: 8) {
                InfoBox(icon: "exclamationmark.triangle", text: t, tint: .orange)
                HStack {
                    if issues.privacy {
                        Button("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Chiudi avviso") { issues.text = nil }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }
}
