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

    /// App trascinate: si mostrano solo queste (percorsi).
    @State private var focus: Set<String>?
    @State private var dropMessage: String?

    var body: some View {
        Group {
            if let r = model.report {
                list(r)
            } else {
                VStack(spacing: 0) {
                    if let m = dropMessage { InfoBox(icon: "info.circle", text: m, tint: .orange).padding(16) }
                    NeedsScanView()
                    DropTip(item: .apps).padding(.bottom, 24)
                }
            }
        }
        .onAppear(perform: takeDrop)
        .onChange(of: model.pendingDrop) { _, _ in takeDrop() }
    }

    private static func key(_ u: URL) -> String { u.resolvingSymlinksInPath().standardizedFileURL.path }

    /// Prende le app trascinate: le mostra da sole e le seleziona (con i loro file di supporto).
    private func takeDrop() {
        guard let d = model.pendingDrop, d.item == .apps else { return }
        model.pendingDrop = nil
        let apps = d.urls.filter { $0.pathExtension.lowercased() == "app" }
        guard !apps.isEmpty else { dropMessage = "Qui si trascinano le app (per esempio dalla cartella Applicazioni)."; return }
        guard let r = model.report else {
            dropMessage = "Per mostrarti le app trascinate serve prima l'analisi: premi «Avvia analisi», poi trascinale di nuovo."
            return
        }
        let wanted = Set(apps.map(Self.key))
        let found = r.apps.filter { wanted.contains(Self.key($0.url)) && $0.bundleID != "com.ignazio.puliziamac" }
        guard !found.isEmpty else {
            dropMessage = "Queste app non sono tra quelle che si possono togliere (app di sistema, Neatnik stesso, o fuori dalla cartella Applicazioni)."
            focus = nil
            return
        }
        focus = Set(found.map { Self.key($0.url) })
        for app in found where !app.isApple { model.setSelected(app.url, true) }
        dropMessage = found.count < apps.count ? "Alcune app trascinate non si possono togliere e non compaiono." : nil
    }

    private func list(_ r: ScanReport) -> some View {
            let apps = sorted(r.apps.filter { app in
                if let focus { return focus.contains(Self.key(app.url)) }
                return app.bundleID != "com.ignazio.puliziamac" && (!hideApple || !app.isApple) && (showRecent || app.unused(days: 180))
            })
            return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                if let focus {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.draw").foregroundStyle(Color.accentColor)
                        Text(focus.count == 1 ? "Mostro solo l'app trascinata, già selezionata con i suoi file." : "Mostro solo le \(focus.count) app trascinate, già selezionate con i loro file.")
                            .font(.callout.bold())
                        Spacer(minLength: 0)
                        Button {
                            self.focus = nil
                        } label: {
                            Label("Mostra tutte le app", systemImage: "xmark.circle")
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
                } else {
                    DropTip(item: .apps)
                }
                if let m = dropMessage { InfoBox(icon: "info.circle", text: m, tint: .orange) }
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
