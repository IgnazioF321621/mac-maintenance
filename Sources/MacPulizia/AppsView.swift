import SwiftUI

struct AppsView: View {
    @EnvironmentObject var model: AppModel
    @State private var onlyUnused = false
    @State private var hideApple = true
    @State private var sortOrder = [KeyPathComparator(\AppEntry.sortLastUsed, order: .forward)]

    var body: some View {
        if let r = model.report {
            let filtered = r.apps.filter { app in
                (!hideApple || !app.isApple) && (!onlyUnused || app.unused(days: 180))
            }
            let apps = filtered.sorted(using: sortOrder)
            VStack(alignment: .leading, spacing: 10) {
                InfoBox(icon: "info.circle",
                        text: "Le app in /Applicazioni con la data dell'ultima apertura secondo macOS. Le app Apple (Pages, Keynote, GarageBand…) si possono reinstallare dall'App Store; quelle di sistema non compaiono qui perché non vanno toccate. Selezionando un'app vengono selezionati anche i suoi file di supporto (preferenze, cache, dati), come fa AppCleaner: li vedrai elencati prima di confermare. Chiudi l'app prima di rimuoverla.")
                HStack(spacing: 20) {
                    Toggle("Solo app non aperte da più di 6 mesi", isOn: $onlyUnused)
                    Toggle("Nascondi app Apple", isOn: $hideApple)
                    Spacer()
                    Text("\(apps.count) app · \(Fmt.bytes(apps.reduce(0) { $0 + $1.size }))").foregroundStyle(.secondary)
                }
                Table(apps, sortOrder: $sortOrder) {
                    TableColumn("") { app in
                        SelectBox(url: app.url, enabled: !app.isApple)
                    }
                    .width(24)
                    TableColumn("App", value: \AppEntry.name) { app in
                        HStack(spacing: 8) {
                            FileIcon(url: app.url)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                Text(app.version.isEmpty ? app.bundleID : "versione \(app.version)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .width(min: 220, ideal: 320)
                    TableColumn("Dimensione", value: \AppEntry.size) { app in
                        Text(Fmt.bytes(app.size)).monospacedDigit()
                    }
                    .width(90)
                    TableColumn("Dati collegati", value: \AppEntry.relatedSize) { app in
                        Text(app.related.isEmpty ? "—" : "\(Fmt.bytes(app.relatedSize)) in \(app.related.count)")
                            .monospacedDigit()
                            .help(app.related.map { $0.name }.joined(separator: "\n"))
                    }
                    .width(120)
                    TableColumn("Ultima apertura", value: \AppEntry.sortLastUsed) { app in
                        Text(Fmt.ago(app.lastUsed))
                            .foregroundStyle(app.unused(days: 180) ? Color.orange : Color.primary)
                    }
                    .width(150)
                    TableColumn("Provenienza", value: \AppEntry.kind) { app in
                        Text(app.kind)
                    }
                    .width(130)
                    TableColumn("") { app in
                        RevealButton(url: app.url)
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
