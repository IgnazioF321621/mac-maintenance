import Foundation
import Darwin

/// Regole di sicurezza fisse. Questa versione dell'app è SOLO LETTURA:
/// nessuna funzione del progetto cancella, sposta o modifica file.
enum Safety {
    static let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

    static var iCloudDrive: URL {
        home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    /// Cartelle di sistema: mai analizzate. I dischi esterni (/Volumes) hanno le loro regole in `ExternalDisk`.
    static let systemPrefixes = ["/System", "/Library", "/private", "/usr", "/bin", "/sbin", "/cores", "/dev", "/opt"]

    /// Pacchetti gestiti da altre app (Foto, Musica, Portachiavi...): mai aperti.
    static let protectedExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary",
        "musiclibrary", "tvlibrary", "keychain", "keychain-db", "imovielibrary", "fcpbundle"
    ]

    static func isProtected(_ url: URL) -> Bool {
        let path = url.path
        if systemPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
        if ExternalDisk.isExternal(path) && ExternalDisk.refusal(url) != nil { return true }
        if path.contains("/Library/Keychains") { return true }
        for component in url.pathComponents {
            let ext = (component as NSString).pathExtension.lowercased()
            if !ext.isEmpty && protectedExtensions.contains(ext) { return true }
        }
        return false
    }

    /// Vero se il file/cartella è "solo nel cloud" (iCloud con Ottimizza spazio).
    /// In quel caso non lo apriamo mai, così l'analisi non fa scaricare nulla.
    static func isCloudOnly(_ url: URL, values: URLResourceValues? = nil) -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            let SF_DATALESS: UInt32 = 0x40000000
            if (st.st_flags & SF_DATALESS) != 0 { return true }
        }
        let v = values ?? (try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]))
        // Solo "non scaricato" è davvero solo nel cloud. ".downloaded" significa che una copia
        // è già sul Mac (magari non l'ultimissima): si può leggere e spostare senza scaricare nulla.
        if v?.isUbiquitousItem == true,
           let status = v?.ubiquitousItemDownloadingStatus,
           status == .notDownloaded {
            return true
        }
        return false
    }

    /// Controlla se l'app ha "Accesso completo al disco" provando solo ad APRIRE
    /// (senza leggere) un file che macOS protegge.
    static func hasFullDiskAccess() -> Bool {
        let probe = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        if let handle = FileHandle(forReadingAtPath: probe) {
            handle.closeFile()
            return true
        }
        return false
    }

    static let fullDiskAccessSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
