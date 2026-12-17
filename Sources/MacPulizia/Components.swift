import SwiftUI
import AppKit

/// Mostrato quando non c'è ancora un'analisi.
struct NeedsScanView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass.circle").font(.system(size: 56)).foregroundStyle(.secondary)
            Text(model.isScanning ? "Analisi in corso…" : "Nessuna analisi ancora").font(.title2.bold())
            Text("Premi «Avvia analisi» in alto a destra. L'analisi legge soltanto: non tocca nessun file.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !model.isScanning {
                Button("Avvia analisi") { model.startScan() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            if model.wasCancelled {
                Text("L'ultima analisi è stata interrotta.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FileIcon: View {
    let url: URL
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .frame(width: 18, height: 18)
    }
}

struct RevealButton: View {
    let url: URL
    var body: some View {
        Button {
            AppModel.revealInFinder(url)
        } label: {
            Image(systemName: "magnifyingglass")
        }
        .buttonStyle(.borderless)
        .help("Mostra nel Finder")
    }
}

struct SizedItemRow: View {
    let item: SizedItem
    var body: some View {
        HStack(spacing: 10) {
            FileIcon(url: item.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.note ?? Fmt.shortPath(item.url))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.bytes(item.size)).monospacedDigit()
            RevealButton(url: item.url)
        }
        .padding(.vertical, 2)
    }
}

struct FileRow: View {
    let file: FileEntry
    var badge: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            FileIcon(url: file.url)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    if let badge {
                        Text(badge)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.green.opacity(0.2)))
                    }
                }
                Text(file.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text("modificato \(Fmt.date(file.modified))").font(.caption).foregroundStyle(.secondary)
            Text(Fmt.bytes(file.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
            PreviewButton(url: file.url)
            BasketButton(url: file.url)
            RevealButton(url: file.url)
        }
        .padding(.vertical, 2)
    }
}

struct InfoBox: View {
    let icon: String
    let text: String
    var tint: Color = .blue
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.08)))
        // Larghezza minima: senza, macOS calcola l'altezza minima con il testo
        // "a una lettera per riga" e la finestra diventa altissima.
        .frame(minWidth: 400)
    }
}

struct SummaryCard: View {
    let title: String
    let icon: String
    let value: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.headline)
            Text(value).font(.system(size: 26, weight: .semibold)).monospacedDigit()
            Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
    }
}

/// Casella di selezione per un elemento da pulire.
struct SelectBox: View {
    @EnvironmentObject var model: AppModel
    let url: URL
    var enabled: Bool = true
    var body: some View {
        Toggle("", isOn: model.binding(for: url))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!enabled || !model.isSelectable(url) || model.isCleaning)
    }
}

struct SelectAllButtons: View {
    @EnvironmentObject var model: AppModel
    let urls: [URL]
    var body: some View {
        HStack {
            Button("Seleziona tutti") { model.select(urls) }
            Button("Nessuno") { model.deselect(urls) }
        }
        .controlSize(.small)
    }
}

/// Intestazione di colonna cliccabile per ordinare (senza NSTableView,
/// che su macOS 27 può chiudere l'app durante gli aggiornamenti).
struct SortHeader<Key: Equatable>: View {
    let title: String
    let key: Key
    @Binding var current: Key
    @Binding var ascending: Bool
    var width: CGFloat? = nil
    var alignment: Alignment = .leading

    var body: some View {
        Button {
            if current == key { ascending.toggle() } else { current = key; ascending = true }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(.caption.bold())
                if current == key {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2)
                }
            }
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(current == key ? Color.primary : Color.secondary)
    }
}

/// Contenitore scorrevole "pigro" usato al posto di List/Table.
struct LazyList<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // Senza questo la finestra cresce fino all'altezza di tutto l'elenco
        // e va oltre lo schermo (barra laterale e intestazioni spariscono).
        .frame(minHeight: 150, idealHeight: 400, maxHeight: .infinity)
    }
}

struct RowDivider: View {
    var body: some View { Divider().padding(.leading, 30) }
}

struct ListSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.headline)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }
}
