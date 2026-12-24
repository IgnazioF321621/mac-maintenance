import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var message: String?

    private var operations: [(id: UUID, date: Date, entries: [LogEntry])] {
        Dictionary(grouping: model.log, by: { $0.operationID })
            .map { (id: $0.key, date: $0.value.first?.date ?? .distantPast, entries: $0.value) }
            .sorted { $0.date > $1.date }
    }

    static func label(_ entries: [LogEntry]) -> String {
        if entries.contains(where: { $0.category == "Riordino" }) { return "Riordino" }
        if entries.contains(where: { $0.category == "Rinomina" || $0.category == "Rinomina cartella" }) { return "Rinomina" }
        if entries.contains(where: { $0.category == "Avvio" }) { return "App all'avvio" }
        if entries.contains(where: { $0.category == CleanupCategory.compressed.rawValue }) { return "Compressione" }
        if entries.contains(where: { $0.category == CleanupCategory.converted.rawValue }) { return "Conversione" }
        if entries.contains(where: { $0.category == CleanupCategory.extracted.rawValue }) { return "Zip aperti" }
        return "Pulizia"
    }

    var body: some View {
        LazyList {
            Section {
                InfoBox(icon: "arrow.uturn.backward.circle",
                        text: "Qui trovi tutto ciò che è stato spostato nel Cestino o riordinato in nuove cartelle, e gli originali dei file compressi. «Ripristina» rimette l'elemento esattamente dov'era (per i file compressi, la versione compressa va nel Cestino). Per le pulizie funziona finché non svuoti il Cestino. Per i file di un disco esterno, collega prima quel disco.")
                if SpaceSaved.total(model.log) > 0 {
                    InfoBox(icon: "leaf.fill",
                            text: "Finora con Neatnik hai liberato \(Fmt.bytes(SpaceSaved.total(model.log)))"
                                + (SpaceSaved.since(model.log).map { ", dal \($0.formatted(date: .long, time: .omitted))" } ?? "")
                                + ". Contano i file messi nel Cestino e quello che hai risparmiato comprimendo e convertendo; quello che hai ripristinato no.",
                            tint: .green)
                }
                if let message {
                    InfoBox(icon: "exclamationmark.triangle", text: message, tint: .orange)
                }
            }
            if model.log.isEmpty {
                Text("Nessuna pulizia ancora.").foregroundStyle(.secondary)
            }
            ForEach(operations, id: \.id) { op in
                Section {
                    ForEach(op.entries) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: entry.restored ? "arrow.uturn.backward.circle.fill" : (entry.category == "Rinomina cartella" ? "folder" : entry.category == "Rinomina" ? "pencil" : "trash"))
                                .foregroundStyle(entry.restored ? Color.green : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.category == "Rinomina" || entry.category == "Rinomina cartella" ? "\(entry.name) → \((entry.trashPath as NSString).lastPathComponent)" : entry.name)
                                    .lineLimit(1).truncationMode(.middle)
                                Text("\(entry.category)\(entry.newSize.map { " · ora pesa \(Fmt.bytes($0))" } ?? "") · era in \(Fmt.shortPath(URL(fileURLWithPath: entry.originalPath).deletingLastPathComponent()))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(Fmt.bytes(entry.size)).monospacedDigit()
                            if entry.restored {
                                Text("Ripristinato").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Button("Ripristina") { message = model.restore(entry.id) }
                                    .controlSize(.small)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("\(Self.label(op.entries)) del \(op.date.formatted(date: .long, time: .shortened)) · \(op.entries.count) elementi · \(Fmt.bytes(op.entries.reduce(0) { $0 + $1.size }))")
                        Spacer()
                        if op.entries.contains(where: { !$0.restored }) {
                            Button("Ripristina tutto") {
                                let errors = model.restoreOperation(op.id)
                                message = errors.isEmpty ? nil : errors.joined(separator: "\n")
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }
}
