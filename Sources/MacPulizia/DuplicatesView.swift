import SwiftUI

struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @State private var shown = 100

    var body: some View {
        if let r = model.report {
            List {
                Section {
                    InfoBox(icon: "info.circle",
                            text: "Due file sono considerati doppioni solo se hanno lo stesso identico contenuto (non basta lo stesso nome). L'etichetta «Da tenere» indica la copia più vecchia, cioè il probabile originale: è solo un suggerimento. Le foto della libreria Foto non vengono toccate: per quelle usa la sezione Foto.")
                    Text("\(r.duplicates.count) gruppi · \(Fmt.bytes(r.duplicatesReclaimable)) recuperabili tenendo una sola copia per gruppo")
                        .font(.headline)
                    HStack {
                        Button("Seleziona tutte le copie (tiene quella «Da tenere»)") { model.selectAllCopies() }
                        Button("Nessuna") { model.deselect(r.duplicates.flatMap { $0.files.map { $0.url } }) }
                    }
                    Text("In ogni gruppo resta sempre almeno una copia: l'app non ti lascia selezionarle tutte.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if r.duplicates.isEmpty {
                    Text("Nessun doppione trovato (file da 512 KB in su).").foregroundStyle(.secondary)
                }
                ForEach(r.duplicates.prefix(shown)) { group in
                    Section {
                        ForEach(group.files) { file in
                            HStack {
                                SelectBox(url: file.url, enabled: model.canSelect(file.url, in: group))
                                FileRow(file: file, badge: file.url == group.suggestedKeep ? "Da tenere" : nil)
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(group.files.count) copie da \(Fmt.bytes(group.size)) · si recuperano \(Fmt.bytes(group.reclaimable))")
                            Spacer()
                            Button("Seleziona le copie") { model.selectCopies(of: group) }
                                .controlSize(.small)
                        }
                    }
                }
                if r.duplicates.count > shown {
                    Button("Mostra altri 100 gruppi") { shown += 100 }
                }
            }
        } else {
            NeedsScanView()
        }
    }
}
