import SwiftUI

struct AppsView: View {
    enum SortKey { case name, size, related, lastUsed, kind }

    @EnvironmentObject var model: AppModel
    @State private var showRecent = false
    @State private var hideApple = true
    @State private var sortKey: SortKey = .lastUsed
    @State private var ascending = true

    private func sorted(_ apps: [AppEntry]) -> [AppEntry] {
        let s: [AppEntry]
        switch sortKey {
        case .name: s = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: s = apps.sorted { $0.size < $1.size }
        case .related: s = apps.sorted { $0.relatedSize < $1.relatedSize }
        case .lastUsed: s = apps.sorted { $0.sortLastUsed < $1.sortLastUsed }
        case .kind: s = apps.sorted { $0.kind < $1.kind }
        }
        return ascending ? s : s.reversed()
    }

    var body: some View {
        if let r = model.report {
            let apps = sorted(r.apps.filter { app in
                app.bundleID != "com.ignazio.puliziamac" && (!hideApple || !app.isApple) && (showRecent || app.unused(days: 180))
            })
            VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                InfoBox(icon: "info.circle",
                        text: "Qui vedi le app che non apri da più di 6 mesi, dalla meno usata: sono le candidate da togliere. Le app che usi sono nascoste (le puoi mostrare con l'interruttore) e comunque segnate «In uso». La data è quella dell'ultima apertura secondo macOS. Le app Apple (Pages, Keynote, GarageBand…) si possono reinstallare dall'App Store; quelle di sistema non compaiono qui perché non vanno toccate. Selezionando un'app vengono selezionati anche i suoi file di supporto (preferenze, cache, dati), come fa AppCleaner: li vedrai elencati prima di confermare. Chiudi l'app prima di rimuoverla.")
                HStack(spacing: 20) {
                    Toggle("Mostra anche le app usate negli ultimi 6 mesi", isOn: $showRecent)
                    Toggle("Nascondi app Apple", isOn: $hideApple)
                    Spacer()
                    Text("\(apps.count) app · \(Fmt.bytes(apps.reduce(0) { $0 + $1.totalSize }))").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Color.clear.frame(width: 20, height: 1)
                    SortHeader(title: "App", key: SortKey.name, current: $sortKey, ascending: $ascending)
                    SortHeader(title: "Dimensione", key: SortKey.size, current: $sortKey, ascending: $ascending, width: 90, alignment: .trailing)
                    SortHeader(title: "Dati collegati", key: SortKey.related, current: $sortKey, ascending: $ascending, width: 120, alignment: .trailing)
                    SortHeader(title: "Ultima apertura", key: SortKey.lastUsed, current: $sortKey, ascending: $ascending, width: 150)
                    SortHeader(title: "Provenienza", key: SortKey.kind, current: $sortKey, ascending: $ascending, width: 130)
                    Color.clear.frame(width: 20, height: 1)
                }
                .padding(.horizontal, 16)
                Divider()
            }
            .padding([.horizontal, .top], 16)
            LazyList {
                if apps.isEmpty {
                    Text(showRecent ? "Nessuna app da mostrare." : "Nessuna app inutilizzata da più di 6 mesi. 👍")
                        .foregroundStyle(.secondary).padding(.top, 12)
                }
                ForEach(apps) { app in
                    AppRow(app: app)
                    RowDivider()
                }
            }
            }
        } else {
            NeedsScanView()
        }
    }
}

struct AppRow: View {
    let app: AppEntry
    var body: some View {
        HStack(spacing: 10) {
            SelectBox(url: app.url, enabled: !app.isApple).frame(width: 20)
            HStack(spacing: 8) {
                FileIcon(url: app.url)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(app.name).lineLimit(1)
                        if !app.unused(days: 30) {
                            Text("In uso")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.25)))
                        }
                    }
                    Text(app.version.isEmpty ? app.bundleID : "versione \(app.version)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Fmt.bytes(app.size)).monospacedDigit().frame(width: 90, alignment: .trailing)
            Text(app.related.isEmpty ? "—" : "\(Fmt.bytes(app.relatedSize)) in \(app.related.count)")
                .monospacedDigit().frame(width: 120, alignment: .trailing)
            Text(Fmt.ago(app.lastUsed))
                .foregroundStyle(app.unused(days: 180) ? Color.orange : Color.primary)
                .frame(width: 150, alignment: .leading)
            Text(app.kind).frame(width: 130, alignment: .leading)
            RevealButton(url: app.url).frame(width: 20)
        }
        .padding(.vertical, 5)
    }
}
