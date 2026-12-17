import SwiftUI

struct LargeFilesView: View {
    enum SortKey { case name, size, activity }

    @EnvironmentObject var model: AppModel
    @State private var onlyOld = false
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
        if let r = model.report {
            let files = sorted(onlyOld ? r.oldLargeFiles : r.largeFiles)
            VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                InfoBox(icon: "info.circle",
                        text: "File più grandi di 100 MB nella tua cartella Inizio e in iCloud Drive (solo quelli già scaricati). «Ultimo uso» è la data in cui macOS ha visto aprire il file; se manca si usa la data di modifica. Clicca sulle intestazioni per ordinare.")
                HStack {
                    Toggle("Mostra solo quelli non usati da più di un anno", isOn: $onlyOld)
                    Spacer()
                    SelectAllButtons(urls: files.map { $0.url })
                }
                InfoBox(icon: "icloud",
                        text: "Attenzione: un file in iCloud Drive spostato nel Cestino sparisce anche dagli altri tuoi dispositivi. Controlla ogni file prima di selezionarlo.",
                        tint: .orange)
                HStack(spacing: 10) {
                    Color.clear.frame(width: 20, height: 1)
                    SortHeader(title: "Nome", key: SortKey.name, current: $sortKey, ascending: $ascending)
                    SortHeader(title: "Dimensione", key: SortKey.size, current: $sortKey, ascending: $ascending, width: 90, alignment: .trailing)
                    SortHeader(title: "Ultimo uso", key: SortKey.activity, current: $sortKey, ascending: $ascending, width: 150)
                    Color.clear.frame(width: 20, height: 1)
                }
                .padding(.horizontal, 16)
                Divider()
            }
            .padding([.horizontal, .top], 16)
            LazyList {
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
                        Text(Fmt.ago(f.lastActivity)).frame(width: 150, alignment: .leading)
                        PreviewButton(url: f.url).frame(width: 20)
                        RevealButton(url: f.url).frame(width: 20)
                    }
                    .padding(.vertical, 5)
                    RowDivider()
                }
            }
            }
        } else {
            NeedsScanView()
        }
    }
}
