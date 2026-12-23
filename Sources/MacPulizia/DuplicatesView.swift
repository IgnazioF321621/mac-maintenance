import SwiftUI

struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @State private var shown = 50
    @State private var expanded: Set<UUID> = []
    @State private var kinds: Set<FileKind> = []

    var body: some View {
        if model.folderScanning {
            FolderScanProgress()
        } else if let fs = model.folderScan {
            content(fs.duplicates, scope: fs)
        } else if let r = model.report {
            content(r.duplicates, scope: nil)
        } else {
            VStack(spacing: 0) {
                if let m = model.folderMessage { InfoBox(icon: "info.circle", text: m, tint: .orange).padding(16) }
                NeedsScanView()
                DropTip(item: .duplicates).padding(.bottom, 24)
            }
        }
    }

    private func content(_ all: [DuplicateGroup], scope: FolderScan?) -> some View {
        let shownGroups = groups(all)
        let reclaimable = all.reduce(Int64(0)) { $0 + $1.reclaimable }
        return LazyList {
            VStack(alignment: .leading, spacing: 8) {
                InfoBox(icon: "info.circle",
                        text: "Due file sono considerati doppioni solo se hanno lo stesso identico contenuto (non basta lo stesso nome). L'etichetta «Da tenere» indica la copia già sistemata (nelle cartelle numerate, con il nome «[Ente] …»), non quella rimasta in Download, Scrivania, INBOX o «Da smistare»; a parità, la più vecchia. È solo un suggerimento: puoi spuntare tu le copie da togliere. Le foto della libreria Foto non vengono toccate: per quelle usa la sezione Foto.")
                if let scope { FolderScanBar(scan: scope) } else { DropTip(item: .duplicates) }
                if let m = model.folderMessage { InfoBox(icon: "info.circle", text: m, tint: .orange) }
                Text("\(all.count) gruppi · \(Fmt.bytes(reclaimable)) recuperabili tenendo una sola copia per gruppo")
                    .font(.headline)
                HStack {
                    Button("Seleziona tutte le copie (tiene quella «Da tenere»)") { all.forEach { model.selectCopies(of: $0) } }
                    Button("Nessuna") { model.deselect(all.flatMap { $0.files.map { $0.url } }) }
                }
                Text("In ogni gruppo resta sempre almeno una copia: l'app non ti lascia selezionarle tutte. Hai un dubbio? Clicca «Confronta» per vedere le copie affiancate, o l'occhio per guardare un file.")
                    .font(.caption).foregroundStyle(.secondary)
                if !all.isEmpty {
                    KindFilterBar(chosen: $kinds, urls: all.compactMap { $0.files.first?.url },
                                  visible: shownGroups.flatMap { $0.files.map(\.url) })
                        .padding(.top, 4)
                }
            }
            if all.isEmpty {
                Text(scope == nil ? "Nessun doppione trovato (file da 512 KB in su)." : "Nessun doppione in queste cartelle.")
                    .foregroundStyle(.secondary).padding(.top, 12)
            }
            ForEach(shownGroups.prefix(shown)) { group in
                DuplicateGroupView(group: group, isExpanded: expanded.contains(group.id)) {
                    expanded.insert(group.id)
                }
            }
            if shownGroups.count > shown {
                Button("Mostra altri 50 gruppi") { shown += 50 }.padding(.top, 12)
            }
        }
    }

    /// I gruppi del tipo scelto (in un gruppo i file sono identici, quindi basta guardare il primo).
    private func groups(_ all: [DuplicateGroup]) -> [DuplicateGroup] {
        kinds.isEmpty ? all : all.filter { g in g.files.first.map { FileKind.matches($0.url, kinds) } ?? false }
    }
}

struct DuplicateGroupView: View {
    @EnvironmentObject var model: AppModel
    let group: DuplicateGroup
    let isExpanded: Bool
    let expand: () -> Void
    static let previewCount = 8

    var body: some View {
        let files = isExpanded ? group.files : Array(group.files.prefix(Self.previewCount))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(group.files.count) copie da \(Fmt.bytes(group.size)) · si recuperano \(Fmt.bytes(group.reclaimable))")
                    .font(.headline)
                Spacer()
                CompareButton(urls: group.files.map(\.url))
                Button("Seleziona le copie") { model.selectCopies(of: group) }
                    .controlSize(.small)
            }
            .padding(.top, 18)
            .padding(.bottom, 4)
            ForEach(files) { file in
                HStack {
                    SelectBox(url: file.url, enabled: model.canSelect(file.url, in: group))
                    FileRow(file: file, badge: file.url == group.suggestedKeep ? "Da tenere" : nil)
                }
                RowDivider()
            }
            if !isExpanded && group.files.count > Self.previewCount {
                Button("Mostra tutte le \(group.files.count) copie") { expand() }
                    .buttonStyle(.link)
                    .padding(.top, 4)
            }
        }
    }
}
