import SwiftUI

/// Riepilogo dopo uno spostamento o una rinomina (1.10): quanti file sono andati a posto,
/// quanti sono rimasti dove erano e perché, con l'elenco dei nomi.
struct WorkSummary: Equatable {
    struct Line: Identifiable, Equatable {
        var id: String { text }
        let icon: String
        let ok: Bool
        let text: String
        var files: [String] = []
    }
    var title: String
    var lines: [Line] = []

    /// Raggruppa i file non riusciti per motivo («è in uso» (3), …).
    static func failures(_ failed: [FailedItem]) -> [Line] {
        Dictionary(grouping: failed, by: { $0.reason })
            .map { reason, items in
                Line(icon: "exclamationmark.triangle.fill", ok: false,
                     text: "\(items.count) non spostati: \(reason)",
                     files: items.map { $0.item.url.lastPathComponent }.sorted())
            }
            .sorted { $0.files.count > $1.files.count }
    }
}

struct WorkSummaryCard: View {
    let summary: WorkSummary
    var onClose: (() -> Void)? = nil
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(summary.title, systemImage: "list.bullet.clipboard").font(.headline)
                Spacer()
                if let onClose {
                    Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Chiudi il riepilogo")
                }
            }
            ForEach(summary.lines) { l in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: l.icon).foregroundStyle(l.ok ? Color.green : Color.orange).frame(width: 18)
                        Text(l.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if !l.files.isEmpty {
                            Button(open.contains(l.id) ? "Nascondi" : "Quali?") {
                                if open.contains(l.id) { open.remove(l.id) } else { open.insert(l.id) }
                            }
                            .buttonStyle(.link).font(.caption)
                        }
                    }
                    if open.contains(l.id) {
                        Text(l.files.prefix(40).joined(separator: "\n") + (l.files.count > 40 ? "\n… e altri \(l.files.count - 40)" : ""))
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .padding(.leading, 26)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Per rimettere tutto com'era: «Cronologia e ripristino».").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.35)))
    }
}

/// Avviso: la proposta di Claude è per un'altra cartella (per esempio un'altra «Pagamenti»). 1.10.
struct WrongFolderBanner: View {
    let folder: URL
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Questa proposta di Claude è per un'altra cartella", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.orange)
            Text("Claude l'ha scritta per «\(folder.lastPathComponent)» in \(Fmt.shortPath(folder.deletingLastPathComponent())), non per la cartella aperta ora. Per non mettere i file nel posto sbagliato non l'ho caricata qui.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    open()
                } label: {
                    Label("Apri «\(folder.lastPathComponent)» e carica lì la proposta", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                Button("Lascia stare", action: dismiss).buttonStyle(.link)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.4)))
    }
}
