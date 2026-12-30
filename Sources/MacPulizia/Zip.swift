import Foundation
import SwiftUI

/// File .zip trovati durante il censimento (1.8.1): si possono aprire subito, così il contenuto entra nell'elenco,
/// oppure saltare. Aprire = estrarre in una cartella accanto con lo stesso nome; lo zip va nel Cestino (ripristinabile).
enum ZipTool {
    static let maxSize: Int64 = 4 * 1_024 * 1_024 * 1_024   // 4 GB

    static func zips(in urls: [URL]) -> [URL] {
        urls.filter { Renamer.realExt($0) == "zip" }
    }

    struct Result {
        var opened: [(zip: URL, folder: URL)] = []
        var failed: [(name: String, reason: String)] = []
        var log: [LogEntry] = []
    }

    /// Estrae con lo strumento di macOS (ditto, come il doppio clic nel Finder). Non sovrascrive mai nulla:
    /// se la cartella c'è già si usa «nome 2». Gli zip aperti vanno nel Cestino con una riga in Cronologia.
    static func open(_ zips: [URL], operationID: UUID, progress: (Int, String) -> Void) -> Result {
        let fm = FileManager.default
        var out = Result()
        for (i, z) in zips.enumerated() {
            progress(i, z.lastPathComponent)
            let size = Int64((try? z.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if Safety.isProtected(z) { out.failed.append((z.lastPathComponent, "cartella protetta")); continue }
            if Safety.isCloudOnly(z) { out.failed.append((z.lastPathComponent, "è solo su iCloud: scaricalo prima")); continue }
            if size > maxSize { out.failed.append((z.lastPathComponent, "troppo grande (oltre 4 GB): aprilo dal Finder")); continue }
            let dir = z.deletingLastPathComponent()
            let dest = Organizer.uniqueDestination(dir, name: Renamer.stem(z))
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", "--noqtn", z.path, dest.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run(); p.waitUntilExit() } catch {
                out.failed.append((z.lastPathComponent, error.localizedDescription)); continue
            }
            guard p.terminationStatus == 0, fm.fileExists(atPath: dest.path) else {
                try? fm.removeItem(at: dest)   // solo la cartella appena creata dall'app, mezza vuota
                out.failed.append((z.lastPathComponent, "non si apre (forse è protetto da password o rovinato)"))
                continue
            }
            // Zip con dentro una sola cartella dello stesso nome («Foto.zip» → «Foto/Foto/…»): si toglie il livello in più.
            if let inner = try? fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
               inner.count == 1, FileDrop.isFolder(inner[0]),
               inner[0].lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
                == dest.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased() {
                let tmp = dir.appendingPathComponent(".neatnik-\(UUID().uuidString)")
                if (try? fm.moveItem(at: inner[0], to: tmp)) != nil {
                    try? fm.removeItem(at: dest)   // ora vuota (al massimo file nascosti di macOS)
                    if (try? fm.moveItem(at: tmp, to: dest)) == nil { try? fm.moveItem(at: tmp, to: dest.appendingPathComponent(inner[0].lastPathComponent)) }
                }
            }
            out.opened.append((z, dest))
            let res = Cleaner.run([CleanupItem(url: z, size: size, category: .extracted,
                                               reason: "Aperto nella cartella «\(dest.lastPathComponent)»")],
                                  operationID: operationID, progress: { _, _ in })
            out.log += res.moved
        }
        return out
    }

    static func summary(_ r: Result) -> String {
        var t = ""
        if !r.opened.isEmpty {
            t = (r.opened.count == 1 ? "Aperto 1 zip" : "Aperti \(r.opened.count) zip")
                + ": il contenuto è nella cartella con lo stesso nome ed è già nell'elenco. Gli zip sono nel Cestino (si rimettono da «Cronologia e ripristino»)."
        }
        if !r.failed.isEmpty {
            t += (t.isEmpty ? "" : " ") + "Non aperti: " + r.failed.prefix(5).map { "\($0.name) (\($0.reason))" }.joined(separator: "; ")
                + (r.failed.count > 5 ? "…" : "") + "."
        }
        return t
    }
}

/// Riquadro «Ho trovato N file zip: Apri / Salta».
struct ZipBanner: View {
    let zips: [URL]
    let busy: Bool
    let open: () -> Void
    let skip: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "doc.zipper").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(zips.count == 1 ? "C'è un file zip: «\(zips[0].lastPathComponent)»" : "Ci sono \(Fmt.number(zips.count)) file zip")
                    .font(.headline)
                Text("Dentro possono esserci altri file da sistemare. «Apri» li estrae in una cartella con lo stesso nome e li aggiunge all'elenco, così li sistemi adesso e non dopo. «Salta» li lascia chiusi. I file già letti non si rileggono.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if zips.count > 1 {
                    Text(zips.prefix(4).map { $0.lastPathComponent }.joined(separator: ", ") + (zips.count > 4 ? "…" : ""))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            Button("Apri") { open() }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            Button("Salta") { skip() }
                .disabled(busy)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.10)))
    }
}
