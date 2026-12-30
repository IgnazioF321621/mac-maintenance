import SwiftUI

struct LargeFilesView: View {
    enum SortKey { case name, size, activity }

    @EnvironmentObject var model: AppModel
    /// nil = scelta automatica.
    @State private var onlyOld: Bool?
    @State private var sortKey: SortKey = .size
    @State private var ascending = false

    private func sorted(_ files: [FileEntry]) -> [FileEntry] {
        let s: [FileEntry]
        switch sortKey {
        case .name: s = files.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: s = files.sorted { $0.size < $1.size }
        case .activity: s = files.sorted { $0.sortActivity < $1.sortActivity }
        }
        return ascending ? s : s.reversed()
    }

    var body: some View {
        sections.onAppear {
            if model.openOnlyOldLarge { onlyOld = true; model.openOnlyOldLarge = false }
        }
    }

    @ViewBuilder
    private var sections: some View {
        if model.folderScanning {
            FolderScanProgress(item: .large)
        } else if let fs = model.folderScan {
            content(fs.large, scope: fs)
        } else if let r = model.report {
            content(r.largeFiles, scope: nil)
        } else {
            NeedsScanView(item: .large, title: "Trova i file più pesanti", text: "Ti mostro i file sopra i 100 MB, a partire da quelli che non usi da più di un anno.",
                          message: model.folderMessage)
        }
    }

    private func content(_ all: [FileEntry], scope: FolderScan?) -> some View {
        let old = all.filter { $0.sortActivity < ScanReport.oneYearAgo }
        // Si parte da quelli fermi da un anno: sono i candidati veri. Nelle cartelle trascinate, tutti.
        let oldOnly = onlyOld ?? (scope == nil && !old.isEmpty)
        let files = sorted(oldOnly ? old : all)
        let total = Fmt.bytes(files.reduce(0) { $0 + $1.size })
        return LazyList {
            if all.isEmpty {
                StepColumn {
                    StepHero(.done, .green, "Nessun file pesante", scope == nil ? "Non hai file sopra i 100 MB." : "In queste cartelle non ci sono file sopra i 100 MB.")
                    if let scope { FolderScanBar(scan: scope) } else { DropTip(item: .large) }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    StepTitle(.large, "\(total) in \(Fmt.number(files.count)) file", "Spunta quelli che non ti servono più.") {
                        Picker("", selection: Binding(get: { oldOnly }, set: { onlyOld = $0 })) {
                            Text("Fermi da un anno").tag(true)
                            Text("Tutti").tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .accessibilityLabel("Quali file mostrare")
                    }
                    if let scope { FolderScanBar(scan: scope) } else { DropTip(item: .large) }
                    if let m = model.folderMessage { InfoBox(icon: "info.circle", text: m, tint: .orange) }
                    HowItWorks(text: "Sono i file più grandi di 100 MB nella tua cartella Inizio e in iCloud Drive, solo quelli già scaricati. «Ultimo uso» è quando macOS ha visto aprire il file; se manca, vale la data di modifica. Un file di iCloud Drive messo nel Cestino sparisce anche dagli altri tuoi dispositivi.")
                    HStack(spacing: 10) {
                        SelectAllButtons(urls: files.map { $0.url }).fixedSize()
                        SortHeader(title: "Nome", key: SortKey.name, current: $sortKey, ascending: $ascending)
                        SortHeader(title: "Dimensione", key: SortKey.size, current: $sortKey, ascending: $ascending, width: 90, alignment: .trailing)
                        SortHeader(title: "Ultimo uso", key: SortKey.activity, current: $sortKey, ascending: $ascending, width: 130)
                        Color.clear.frame(width: 50, height: 1)
                    }
                    .padding(.top, 4)
                    Divider()
                }
                if files.isEmpty {
                    Text("Nessuno è fermo da più di un anno. 👍").foregroundStyle(.secondary).padding(.top, 12)
                }
                ForEach(files) { f in
                    HStack(spacing: 10) {
                        SelectBox(url: f.url).frame(width: 20)
                        HStack(spacing: 8) {
                            FileIcon(url: f.url)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.name).lineLimit(1).truncationMode(.middle)
                                Text(f.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Fmt.bytes(f.size)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        Text(Fmt.ago(f.lastActivity)).frame(width: 130, alignment: .leading)
                        PreviewButton(url: f.url).frame(width: 20)
                        RevealButton(url: f.url).frame(width: 20)
                    }
                    .padding(.vertical, 5)
                    RowDivider()
                }
            }
        }
    }
}
