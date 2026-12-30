import SwiftUI

struct AppsView: View {
    enum SortKey { case name, size, lastUsed }

    @EnvironmentObject var model: AppModel
    @State private var showRecent = false
    @State private var hideApple = true
    @State private var sortKey: SortKey = .lastUsed
    @State private var ascending = true

    private func sorted(_ apps: [AppEntry]) -> [AppEntry] {
        let s: [AppEntry]
        switch sortKey {
        case .name: s = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: s = apps.sorted { $0.totalSize < $1.totalSize }
        case .lastUsed: s = apps.sorted { $0.sortLastUsed < $1.sortLastUsed }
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
                NeedsScanView(item: .apps, title: "Trova le app che non usi", text: "Ti mostro quelle che non apri da più di sei mesi, con tutti i loro file.",
                              message: dropMessage)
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
        let total = Fmt.bytes(apps.reduce(0) { $0 + $1.totalSize })
        return LazyList {
            VStack(alignment: .leading, spacing: 10) {
                if let focus {
                    StepTitle(.apps, focus.count == 1 ? "L'app che hai trascinato" : "Le \(focus.count) app che hai trascinato", "Già scelte, con i loro file.") {
                        Button("Mostra tutte le app") { Motion.run { self.focus = nil } }
                    }
                } else {
                    StepTitle(.apps, "\(total) in \(Fmt.number(apps.count)) app", showRecent ? "Spunta quelle da togliere." : "Non le apri da più di sei mesi. Spunta quelle da togliere.") {
                        Picker("", selection: $showRecent) {
                            Text("Poco usate").tag(false)
                            Text("Tutte").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .accessibilityLabel("Quali app mostrare")
                    }
                    DropTip(item: .apps)
                }
                if let m = dropMessage { InfoBox(icon: "info.circle", text: m, tint: .orange) }
                Fold("Opzioni e come funziona", icon: "questionmark.circle") {
                    Toggle("Nascondi le app Apple", isOn: $hideApple)
                    Text("Insieme all'app si scelgono anche i suoi file (preferenze, cache, dati): li vedi elencati prima di confermare. Chiudi l'app prima di toglierla. La data è l'ultima apertura secondo macOS. Le app di sistema non compaiono.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 380, alignment: .leading)
                }
                HStack(spacing: 10) {
                    Color.clear.frame(width: 20, height: 1)
                    SortHeader(title: "App", key: SortKey.name, current: $sortKey, ascending: $ascending)
                    SortHeader(title: "Spazio con i dati", key: SortKey.size, current: $sortKey, ascending: $ascending, width: 120, alignment: .trailing)
                    SortHeader(title: "Ultima apertura", key: SortKey.lastUsed, current: $sortKey, ascending: $ascending, width: 150)
                    Color.clear.frame(width: 20, height: 1)
                }
                .padding(.top, 4)
                Divider()
            }
            if apps.isEmpty {
                Text(showRecent ? "Nessuna app da mostrare." : "Usi tutte le tue app. 👍").foregroundStyle(.secondary).padding(.top, 12)
            }
            ForEach(apps) { app in
                AppRow(app: app)
                RowDivider()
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
                    Text((app.version.isEmpty ? app.bundleID : "versione \(app.version)") + " · \(app.kind)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Fmt.bytes(app.totalSize)).monospacedDigit().frame(width: 120, alignment: .trailing)
                .help(app.related.isEmpty ? "Solo l'app" : "App \(Fmt.bytes(app.size)), dati \(Fmt.bytes(app.relatedSize)) in \(app.related.count) elementi")
            Text(Fmt.ago(app.lastUsed))
                .foregroundStyle(app.unused(days: 180) ? Color.orange : Color.primary)
                .frame(width: 150, alignment: .leading)
            RevealButton(url: app.url).frame(width: 20)
        }
        .padding(.vertical, 5)
    }
}
