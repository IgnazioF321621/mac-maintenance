import SwiftUI

struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @State private var shown = 50
    @State private var expanded: Set<UUID> = []
    @State private var kinds: Set<FileKind> = []

    var body: some View {
        if let r = model.report {
            LazyList {
                VStack(alignment: .leading, spacing: 8) {
                    InfoBox(icon: "info.circle",
                            text: "Due file sono considerati doppioni solo se hanno lo stesso identico contenuto (non basta lo stesso nome). L'etichetta «Da tenere» indica la copia più vecchia, cioè il probabile originale: è solo un suggerimento. Le foto della libreria Foto non vengono toccate: per quelle usa la sezione Foto.")
                    Text("\(r.duplicates.count) gruppi · \(Fmt.bytes(r.duplicatesReclaimable)) recuperabili tenendo una sola copia per gruppo")
                        .font(.headline)
                    HStack {
                        Button("Seleziona tutte le copie (tiene quella «Da tenere»)") { model.selectAllCopies() }
                        Button("Nessuna") { model.deselect(r.duplicates.flatMap { $0.files.map { $0.url } }) }
                    }
                    Text("In ogni gruppo resta sempre almeno una copia: l'app non ti lascia selezionarle tutte. Hai un dubbio? Clicca «Confronta» per vedere le copie affiancate, o l'occhio per guardare un file.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !r.duplicates.isEmpty {
                        KindFilterBar(chosen: $kinds, urls: r.duplicates.compactMap { $0.files.first?.url },
                                      visible: groups(r).flatMap { $0.files.map(\.url) })
                            .padding(.top, 4)
                    }
                }
                if r.duplicates.isEmpty {
                    Text("Nessun doppione trovato (file da 512 KB in su).").foregroundStyle(.secondary).padding(.top, 12)
                }
                ForEach(groups(r).prefix(shown)) { group in
                    DuplicateGroupView(group: group, isExpanded: expanded.contains(group.id)) {
                        expanded.insert(group.id)
                    }
                }
                if groups(r).count > shown {
                    Button("Mostra altri 50 gruppi") { shown += 50 }.padding(.top, 12)
                }
            }
        } else {
            NeedsScanView()
        }
    }

    /// I gruppi del tipo scelto (in un gruppo i file sono identici, quindi basta guardare il primo).
    private func groups(_ r: ScanReport) -> [DuplicateGroup] {
        kinds.isEmpty ? r.duplicates : r.duplicates.filter { g in g.files.first.map { FileKind.matches($0.url, kinds) } ?? false }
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
