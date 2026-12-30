import Foundation

/// Scarica da iCloud i file che sono «solo nel cloud» (anche quelli che il Finder mostra senza nuvoletta,
/// ma che sul disco sono ancora segnaposto vuoti), così Organizza e Rinomina non li saltano più.
/// Solo lettura: chiede a macOS di scaricarli, non sposta e non cambia niente.
enum CloudFetch {
    struct Outcome {
        /// Arrivati sul Mac.
        var fetched: [URL] = []
        /// Ancora solo su iCloud (lenti, rete assente o spazio insufficiente).
        var left: [URL] = []
        /// Non scaricati perché sul disco non c'è abbastanza spazio libero.
        var noSpace = false
        var bytes: Int64 = 0
    }

    /// Spazio da lasciare sempre libero sul disco dopo il download.
    static let keepFree: Int64 = 3_000_000_000

    /// Quanto pesano (dimensione dichiarata da iCloud).
    static func size(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, u in
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey])
            return sum + Int64(v?.totalFileSize ?? v?.fileSize ?? 0)
        }
    }

    static func freeSpace() -> Int64 {
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int64(v?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    /// Ancora solo nel cloud? (URL nuovo: quello vecchio ricorda lo stato di prima.)
    static func stillCloud(_ u: URL) -> Bool { Safety.isCloudOnly(URL(fileURLWithPath: u.path)) }

    /// Chiede il download e aspetta che arrivino (al massimo `timeout` secondi senza progressi).
    /// `progress(arrivati, totale)` si chiama mentre aspetta.
    static func download(_ urls: [URL], timeout: Double = 120,
                         progress: @escaping @Sendable (Int, Int) -> Void) async -> Outcome {
        var out = Outcome()
        let wanted = urls.filter { stillCloud($0) }
        out.fetched = urls.filter { !wanted.contains($0) }
        guard !wanted.isEmpty else { return out }
        out.bytes = size(of: wanted)
        if out.bytes > 0, freeSpace() - out.bytes < keepFree {
            out.noSpace = true
            out.left = wanted
            return out
        }
        for u in wanted { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
        var left = wanted
        var idle = 0.0
        progress(urls.count - left.count, urls.count)
        while !left.isEmpty && idle < timeout {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let now = left.filter { stillCloud($0) }
            if now.count < left.count { idle = 0 } else { idle += 1.5 }
            left = now
            progress(urls.count - left.count, urls.count)
        }
        out.left = left
        out.fetched = urls.filter { u in !left.contains(u) }
        return out
    }

    /// Frase per l'utente quando qualcosa resta su iCloud.
    static func leftText(_ o: Outcome) -> String? {
        guard !o.left.isEmpty else { return nil }
        if o.noSpace {
            return "\(Fmt.number(o.left.count)) file sono solo su iCloud e pesano \(Fmt.bytes(o.bytes)): sul Mac non c'è abbastanza spazio libero per scaricarli, quindi restano dove sono."
        }
        return "\(Fmt.number(o.left.count)) file stanno ancora scaricando da iCloud (es. «\(o.left[0].lastPathComponent)»): per ora restano dove sono. Riprova fra qualche minuto."
    }
}
