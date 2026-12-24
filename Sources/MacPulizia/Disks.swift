import Foundation
import SwiftUI
import AppKit
import Darwin

/// Dischi esterni (1.12): Neatnik ci lavora solo quando li scegli tu, mai durante l'analisi del Mac.
/// Restano fuori i dischi di Time Machine, di rete, di sola lettura e le cartelle di sistema di altri computer.
/// Tutto resta sullo stesso disco: niente passa dal disco al Mac o viceversa, e il Cestino è quello del disco.
enum ExternalDisk {
    // MARK: Percorsi (solo testo, il disco non viene letto)

    static func isExternal(_ path: String) -> Bool { path == "/Volumes" || path.hasPrefix("/Volumes/") }

    /// "/Volumes/LaCie" per ogni file di quel disco. nil = non è su un disco esterno.
    static func volume(of path: String) -> String? {
        guard path.hasPrefix("/Volumes/") else { return nil }
        let comps = path.split(separator: "/", omittingEmptySubsequences: true)
        guard comps.count >= 2 else { return nil }
        return "/Volumes/" + comps[1]
    }

    static func isVolumeRoot(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return volume(of: p) == p
    }

    static func name(ofVolume volume: String) -> String { (volume as NSString).lastPathComponent }

    /// Il nome del disco su cui sta il file (nil = sul Mac).
    static func name(for path: String) -> String? { volume(of: path).map(name(ofVolume:)) }

    /// Cartelle di sistema in cima a un disco con macOS o Windows installato.
    static let systemTop: Set<String> = ["system", "library", "applications", "private", "usr", "bin", "sbin", "opt", "cores", "dev",
                                         "windows", "program files", "program files (x86)", "programdata"]
    /// Cartelle di servizio che stanno in cima a molti dischi.
    static let serviceTop: Set<String> = [".trashes", ".spotlight-v100", ".fseventsd", ".documentrevisions-v100", ".temporaryitems",
                                          "system volume information", "$recycle.bin", "recycler", "tmbootpicker.efi", "backup_manifest.plist"]
    /// Parti di una Libreria di macOS copiata sul disco (es. la copia della cartella Inizio di un altro Mac).
    static let libraryParts: Set<String> = ["application support", "preferences", "containers", "group containers", "caches", "mail",
                                            "messages", "keychains", "mobile documents", "cloudstorage", "photos", "safari", "cookies",
                                            "calendars", "accounts", "launchagents", "logs", "webkit", "httpstorages", "saved application state"]
    static let backupExtensions: Set<String> = ["sparsebundle", "backupbundle", "sparseimage", "backupdb"]

    /// Perché un punto del disco non si tocca (`rel` = cartelle e file a partire dalla cima del disco). nil = si può.
    static func blockedInside(_ rel: [String], hasSystem: Bool) -> String? {
        let low = rel.map { $0.lowercased() }
        if low.contains("..") { return "Percorso non valido" }
        guard let top = low.first else { return nil }
        if serviceTop.contains(top) { return "Cartella di servizio del disco: non si tocca." }
        if hasSystem && systemTop.contains(top) { return "Cartella di sistema di un altro computer: non si tocca." }
        if low.contains(where: { backupExtensions.contains(($0 as NSString).pathExtension) }) { return "È un backup: non si tocca." }
        for (a, b) in zip(low, low.dropFirst()) where a == "library" && libraryParts.contains(b) {
            return "Dati di app copiati da un Mac: non si toccano."
        }
        return nil
    }

    /// Nomi che in cima al disco dicono «questo disco è tutto di Time Machine» (formato nuovo, APFS).
    /// Sui dischi in formato Mac OS esteso i backup stanno nella cartella «Backups.backupdb» e accanto possono
    /// esserci file normali: lì si blocca solo quella cartella (1.12.1), vedi `backupExtensions`.
    static func looksLikeTimeMachine(_ names: [String]) -> Bool {
        names.contains { n in
            let l = n.lowercased()
            return l == "backup_manifest.plist"
                || l.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}\.(previous|interrupted|inprogress|backup)$"#, options: .regularExpression) != nil
        }
    }

    // MARK: Stato del disco

    private struct Mount { let device: Int32; let device2: Int32; let flags: UInt32; let type: String }

    /// Il disco montato proprio in `volume`. nil = non collegato, o un collegamento al disco del Mac («Macintosh HD»).
    private static func mount(_ volume: String) -> Mount? {
        var s = statfs()
        guard statfs(volume, &s) == 0, mountPoint(s) == volume else { return nil }
        return Mount(device: s.f_fsid.val.0, device2: s.f_fsid.val.1, flags: s.f_flags,
                     type: withUnsafeBytes(of: s.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
    }

    private static func mountPoint(_ s: statfs) -> String {
        withUnsafeBytes(of: s.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private struct Known { let device: Int32; let device2: Int32; let read: Date; let timeMachine: Bool; let hasSystem: Bool; let id: String?; var unreadable: Error? = nil }
    private static let lock = NSLock()
    private static var known: [String: Known] = [:]

    /// Cosa c'è in cima al disco. Si rilegge ogni due minuti o quando si collega un altro disco.
    private static func inspect(_ volume: String, _ m: Mount) -> Known {
        lock.lock()
        let old = known[volume]
        lock.unlock()
        if let old, old.device == m.device, old.device2 == m.device2, Date().timeIntervalSince(old.read) < 120 { return old }
        let fm = FileManager.default
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: volume) } catch {
            // Non si ricorda: appena dai il permesso, il disco torna utilizzabile.
            return Known(device: m.device, device2: m.device2, read: .distantPast, timeMachine: false, hasSystem: false, id: nil, unreadable: error)
        }
        // Formato Mac OS esteso (hfs): Time Machine scrive solo in «Backups.backupdb», che è già bloccata, e il resto del disco
        // è dell'utente. Vale anche se il disco è ancora scelto in Time Machine o ha un suo vecchio file nascosto
        // (il LaCie di Ignazio, 2026-12-24). Gli altri formati (APFS) sono dischi interi di Time Machine.
        let k = Known(device: m.device, device2: m.device2, read: Date(),
                      timeMachine: m.type != "hfs" && (looksLikeTimeMachine(names) || timeMachineDisks().contains(volume)),
                      hasSystem: fm.fileExists(atPath: volume + "/System/Library/CoreServices")
                          || fm.fileExists(atPath: volume + "/Windows/System32"),
                      id: (try? URL(fileURLWithPath: volume).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString)
        lock.lock()
        known[volume] = k
        lock.unlock()
        return k
    }

    /// Dimentica quello che si sapeva dei dischi (per l'autotest).
    static func forget() {
        lock.lock(); defer { lock.unlock() }
        known = [:]
    }

    /// I dischi che questo Mac usa per Time Machine e che ora sono collegati (sola lettura, tramite tmutil).
    private static func timeMachineDisks() -> Set<String> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        p.arguments = ["destinationinfo", "-X"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let list = plist["Destinations"] as? [[String: Any]] else { return [] }
        return Set(list.compactMap { $0["MountPoint"] as? String })
    }

    /// Identificativo del disco, per non confondere due dischi con lo stesso nome. nil = il disco non ne ha uno.
    static func identifier(for path: String) -> String? {
        guard let v = volume(of: path), let m = mount(v) else { return nil }
        return inspect(v, m).id
    }

    /// Perché su questo disco non si può lavorare. nil = va bene.
    static func problem(volume v: String) -> String? {
        let name = name(ofVolume: v)
        guard let m = mount(v), m.flags & UInt32(MNT_ROOTFS) == 0, m.flags & UInt32(MNT_DONTBROWSE) == 0 else {
            return "Il disco «\(name)» non è collegato: collegalo e riprova."
        }
        if m.flags & UInt32(MNT_LOCAL) == 0 {
            return "«\(name)» è un disco di rete: lì il Cestino non è garantito e non potrei annullare, quindi non lo tocco."
        }
        let k = inspect(v, m)
        if let e = k.unreadable { return "Non riesco a leggere il disco «\(name)»: " + FolderReader.reason(e, external: true) }
        if k.timeMachine { return "«\(name)» è un disco di Time Machine: contiene i backup, quindi non lo tocco." }
        if m.flags & UInt32(MNT_RDONLY) != 0 {
            return "«\(name)» si può solo leggere (succede con i dischi formattati per Windows, NTFS): qui non posso spostare né rinominare nulla."
        }
        return nil
    }

    /// Il disco non si legge perché macOS non ha dato il permesso a Neatnik.
    static func needsPermission(_ path: String) -> Bool {
        guard let v = volume(of: path), let m = mount(v), let e = inspect(v, m).unreadable else { return false }
        return FolderReader.isPrivacy(e)
    }

    /// Perché un file o una cartella su un disco esterno non si tocca. nil = va bene (o non è su un disco esterno).
    static func refusal(_ url: URL) -> String? {
        let path = url.standardizedFileURL.path
        guard isExternal(path) else { return nil }
        guard let v = volume(of: path) else { return "Scegli un disco o una sua cartella." }
        if let why = problem(volume: v) { return why }
        // Un collegamento che porta fuori dal disco (per esempio al disco del Mac) non vale come cartella del disco.
        var s = statfs()
        if statfs(path, &s) == 0, mountPoint(s) != v { return "È un collegamento a un altro disco: non si tocca." }
        guard let m = mount(v) else { return "Il disco «\(name(ofVolume: v))» non è collegato: collegalo e riprova." }
        return blockedInside(Array(path.split(separator: "/").map(String.init).dropFirst(2)), hasSystem: inspect(v, m).hasSystem)
    }

    /// Origine e destinazione sullo stesso disco? Fra dischi diversi macOS copierebbe e poi cancellerebbe.
    static func sameDisk(_ a: URL, _ b: URL) -> Bool {
        volume(of: a.standardizedFileURL.path) == volume(of: b.standardizedFileURL.path)
    }

    // MARK: Un file nuovo creato sul Mac da mettere sul disco (Comprimi, Converti)

    /// Copia il file appena creato accanto alla destinazione, con un nome temporaneo, e controlla che sia identico.
    /// Così un disco pieno o staccato a metà non lascia mai un file rovinato al posto dell'originale.
    /// Sul Mac non serve: restituisce il file com'è.
    static func stage(_ tmp: URL, in dir: URL) throws -> URL {
        guard let v = volume(of: dir.standardizedFileURL.path) else { return tmp }
        let fm = FileManager.default
        let size = Int64((try fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0)
        let free = Int64((try? URL(fileURLWithPath: v).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? 0)
        guard free > size + 50_000_000 else { throw CompError("sul disco «\(name(ofVolume: v))» non c'è abbastanza spazio libero") }
        let staged = dir.appendingPathComponent(".neatnik-\(UUID().uuidString)").appendingPathExtension(tmp.pathExtension)
        do {
            try fm.copyItem(at: tmp, to: staged)
            guard fm.contentsEqual(atPath: tmp.path, andPath: staged.path) else { throw CompError("la copia sul disco non è identica") }
        } catch {
            try? fm.removeItem(at: staged)   // è il file appena creato dall'app
            throw error
        }
        return staged
    }
}

// MARK: - Dischi collegati

/// I dischi esterni collegati adesso. Si aggiorna quando ne colleghi o stacchi uno.
@MainActor
final class DiskList: ObservableObject {
    static let shared = DiskList()

    struct Disk: Identifiable, Equatable {
        var id: String { url.path }
        let url: URL
        let name: String
        /// Perché non si può usare (nil = si può).
        let problem: String?
    }

    @Published private(set) var disks: [Disk] = []
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: n, object: nil, queue: .main) { _ in
                Task { @MainActor in DiskList.shared.refresh() }
            })
        }
        refresh()
    }

    func refresh() {
        Task.detached(priority: .utility) {
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
            let list = urls.map(\.standardizedFileURL).filter { ExternalDisk.isVolumeRoot($0) }.map {
                Disk(url: $0, name: ExternalDisk.name(ofVolume: $0.path), problem: ExternalDisk.problem(volume: $0.path))
            }
            await MainActor.run { DiskList.shared.disks = list }
        }
    }
}

/// Menu «Dischi esterni»: compare solo se ne hai uno collegato. Scegliere qui equivale a trascinare la cartella.
struct DiskMenu: View {
    let item: SidebarItem
    @EnvironmentObject var model: AppModel
    @ObservedObject private var list = DiskList.shared

    var body: some View {
        if item != .apps, !list.disks.isEmpty {
            Menu {
                ForEach(list.disks) { d in
                    Section(d.name) {
                        if let why = d.problem {
                            Button("Non si può usare: perché?") {
                                ReadIssues.shared.show(why, privacy: ExternalDisk.needsPermission(d.url.path))
                            }
                        } else {
                            // L'icona si mette a una cartella, non al disco intero.
                            if item != .folderIcons { Button("Tutto il disco") { model.handleDrop([d.url], for: item) } }
                            Button("Scegli una cartella…") { choose(in: d.url) }
                        }
                    }
                }
            } label: {
                Label("Dischi esterni", systemImage: "externaldrive")
            }
            .fixedSize()
            // Tornando nell'app (per esempio dopo aver dato il permesso) lo stato dei dischi si rilegge.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in list.refresh() }
            .help("Lavora su un disco esterno collegato. I file restano sul disco: niente passa sul Mac.")
        }
    }

    private func choose(in disk: URL) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Usa questa"
        panel.message = "Scegli una cartella del disco «\(disk.lastPathComponent)»."
        panel.directoryURL = disk
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL else { return }
        model.handleDrop([url], for: item)
    }
}
