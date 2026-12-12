import SwiftUI

struct LargeFilesView: View {
    @EnvironmentObject var model: AppModel
    @State private var onlyOld = false
    @State private var sortOrder = [KeyPathComparator(\FileEntry.size, order: .reverse)]

    var body: some View {
        if let r = model.report {
            let base = onlyOld ? r.oldLargeFiles : r.largeFiles
            let files = base.sorted(using: sortOrder)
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
                Table(files, sortOrder: $sortOrder) {
                    TableColumn("") { f in
                        SelectBox(url: f.url)
                    }
                    .width(24)
                    TableColumn("Nome", value: \FileEntry.name) { f in
                        HStack(spacing: 8) {
                            FileIcon(url: f.url)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.name).lineLimit(1).truncationMode(.middle)
                                Text(f.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .width(min: 260, ideal: 420)
                    TableColumn("Dimensione", value: \FileEntry.size) { f in
                        Text(Fmt.bytes(f.size)).monospacedDigit()
                    }
                    .width(90)
                    TableColumn("Ultimo uso", value: \FileEntry.sortActivity) { f in
                        Text(Fmt.ago(f.lastActivity))
                    }
                    .width(140)
                    TableColumn("") { f in
                        RevealButton(url: f.url)
                    }
                    .width(30)
                }
            }
            .padding(16)
        } else {
            NeedsScanView()
        }
    }
}
