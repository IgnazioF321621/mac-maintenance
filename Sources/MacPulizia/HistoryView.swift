import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var message: String?
    /// Il lavoro aperto: uno alla volta.
    @State private var open: UUID?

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

    private static func icon(_ label: String) -> String {
        switch label {
        case "Riordino": return SidebarItem.organize.icon
        case "Rinomina": return SidebarItem.rename.icon
        case "App all'avvio": return SidebarItem.startup.icon
        case "Compressione": return SidebarItem.compress.icon
        case "Conversione": return SidebarItem.convert.icon
        case "Zip aperti": return "doc.zipper"
        default: return "trash"
        }
    }

    var body: some View {
        let saved = SpaceSaved.total(model.log)
        LazyList {
            if model.log.isEmpty {
                StepColumn {
                    StepHero(.icon(SidebarItem.history.icon), SidebarItem.history.color, "Ancora niente da annullare", "Qui trovi tutto quello che Neatnik sposta, rinomina o comprime, e lo rimetti com'era.")
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    StepTitle(.history, saved > 0 ? "\(Fmt.bytes(saved)) liberati finora" : "Che cosa hai fatto", "Per tornare indietro premi «Rimetti com'era» accanto al lavoro.")
                    if let message { InfoBox(icon: "exclamationmark.triangle", text: message, tint: .orange) }
                    HowItWorks(text: "Ogni elemento torna esattamente dov'era; per i file compressi, la versione compressa va nel Cestino. Funziona finché non svuoti il Cestino. Per i file di un disco esterno, collega prima quel disco. Lo spazio liberato conta i file messi nel Cestino e quello risparmiato comprimendo e convertendo, non ciò che hai ripristinato.")
                }
                .padding(.bottom, 8)
                ForEach(operations, id: \.id) { op in
                    let label = Self.label(op.entries)
                    HStack(spacing: 12) {
                        FoldHeader(title: label, icon: Self.icon(label), tint: SidebarItem.history.color,
                                   detail: "\(op.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "it_IT")))) · \(Fmt.count(op.entries.count, "elemento", "elementi"))",
                                   isOpen: open == op.id) { open = open == op.id ? nil : op.id }
                        if op.entries.contains(where: { !$0.restored }) {
                            Button("Rimetti com'era") {
                                let errors = model.restoreOperation(op.id)
                                Motion.run { message = errors.isEmpty ? nil : errors.joined(separator: "\n") }
                            }
                            .controlSize(.small)
                        } else {
                            Label("Rimesso", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(open == op.id ? op.entries : []) { row($0) }
                    Divider()
                }
            }
        }
    }

    private func row(_ entry: LogEntry) -> some View {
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
                Text("Rimesso").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Rimetti") { message = model.restore(entry.id) }.controlSize(.small)
            }
        }
        .padding(.leading, 34).padding(.vertical, 4)
    }
}
