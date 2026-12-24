import Foundation
import Photos

/// L'unico punto dell'app che può cambiare la libreria Foto, e solo per eliminare le foto scelte dall'utente (1.12.0).
/// Neatnik passa la richiesta a Foto: macOS mostra la sua conferma e le foto vanno in «Eliminati di recente».
/// scripts/make-app.sh ferma la compilazione se una richiesta di modifica compare in un altro file,
/// o se qui ne compare una diversa dall'eliminazione.
enum PhotoDeleter {
    struct Outcome: Equatable {
        /// Quelle che non ci sono più nella libreria: si ricontrolla sempre, senza fidarsi della sola risposta.
        var deleted: Set<String> = []
        /// Quelle che Foto non permette di eliminare.
        var refused = 0
        var userCancelled = false
        var error: String?
    }

    private final class ReplyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var answered = false
        private var failure: NSError?
        func set(_ e: Error?) { lock.lock(); answered = true; failure = e as NSError?; lock.unlock() }
        var reply: (answered: Bool, error: NSError?) { lock.lock(); defer { lock.unlock() }; return (answered, failure) }
    }

    /// Le foto ancora nella libreria (quelle in «Eliminati di recente» non contano).
    private static func present(_ ids: [String]) -> [PHAsset] {
        var found: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in found.append(a) }
        return found
    }

    /// `giveUp`: l'utente ha premuto «Smetti di aspettare». Serve perché a volte Foto non risponde mai
    /// (difetto noto di Apple, per esempio con certe foto RAW).
    static func delete(_ ids: [String], giveUp: @escaping @Sendable () -> Bool) async -> Outcome {
        var out = Outcome()
        guard PhotoLibrary.allowed else {
            out.error = "Manca il permesso per la libreria Foto."
            return out
        }
        let assets = present(ids)
        let allowed = assets.filter { $0.canPerform(.delete) }
        out.refused = assets.count - allowed.count
        if !allowed.isEmpty {
            let box = ReplyBox()
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(allowed as NSArray)
            }, completionHandler: { _, error in box.set(error) })
            let allowedIDs = allowed.map { $0.localIdentifier }
            while !box.reply.answered, !giveUp() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if present(allowedIDs).isEmpty { break }
            }
            let reply = box.reply
            if let e = reply.error {
                // 3072 = l'utente ha premuto «Non eliminare» nella finestra di macOS.
                if e.domain == "PHPhotosErrorDomain", e.code == 3072 { out.userCancelled = true } else { out.error = e.localizedDescription }
            }
        }
        out.deleted = Set(ids).subtracting(present(ids).map { $0.localIdentifier })
        if !allowed.isEmpty, out.deleted.isEmpty, !out.userCancelled, out.error == nil {
            out.error = "Foto non ha risposto. Chiudi e riapri Neatnik prima di riprovare, oppure elimina queste foto direttamente dall'app Foto. Se confermi la finestra di macOS più tardi, rifai l'analisi."
        }
        return out
    }
}
