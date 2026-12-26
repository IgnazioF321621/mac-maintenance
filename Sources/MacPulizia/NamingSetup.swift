import SwiftUI

/// Apre la scelta dello stile: al primo avvio su un Mac nuovo, da «Impostazioni…» (⌘,) o dai pulsanti di Rinomina e Organizza.
@MainActor
final class NamingCenter: ObservableObject {
    static let shared = NamingCenter()

    struct Request: Identifiable { let id = UUID(); let page: NamingSetupView.Page; let firstRun: Bool; var section: NamingSection? }
    @Published var request: Request?

    private var isNew = false

    /// All'avvio, prima che l'app scriva qualcosa sul disco.
    func checkFirstRun() { isNew = NamingPrefs.shared.needsSetup() }

    /// A finestra aperta: se l'app è nuova su questo Mac, chiede subito come si vogliono i nomi.
    func openIfNew() {
        guard isNew, request == nil else { return }
        isNew = false
        request = Request(page: .names, firstRun: true)
    }

    func show(_ page: NamingSetupView.Page) {
        guard request == nil else { return }
        request = Request(page: page, firstRun: false)
    }

    /// Il formato di una sezione. Dalle impostazioni prende il posto della finestra aperta.
    func show(_ section: NamingSection) {
        guard request?.firstRun != true, request?.section == nil else { return }
        request = Request(page: .names, firstRun: false, section: section)
    }

    /// Un formato è cambiato: si ridisegnano le sezioni che lo mostrano.
    func changed() { objectWillChange.send() }
}

struct NamingSheet: ViewModifier {
    let model: AppModel
    @ObservedObject private var center = NamingCenter.shared

    func body(content: Content) -> some View {
        content.sheet(item: $center.request) { r in
            if let s = r.section {
                SectionNamesView(model: model, section: s) { center.request = nil }
            } else {
                NamingSetupView(model: model, page: r.page, firstRun: r.firstRun) { center.request = nil }
                    .interactiveDismissDisabled(r.firstRun)
            }
        }
        .onAppear { center.openIfNew() }
    }
}

/// «Come vuoi i nomi?» e «Quali cartelle?», con un esempio che cambia mentre si sceglie.
struct NamingSetupView: View {
    enum Page: String, CaseIterable, Identifiable {
        case names = "Nomi dei file", folders = "Cartelle"
        var id: String { rawValue }
    }

    let model: AppModel
    let firstRun: Bool
    let onClose: () -> Void
    @State private var page: Page
    @State private var style: NameStyle
    @State private var plan: FolderPlan
    @State private var usePlan: Bool
    @State private var usesClaude: Bool
    @State private var remembered: Int
    /// Cartelle già presenti in Documenti: lette solo quando si preme il pulsante (macOS può chiedere il permesso).
    @State private var existing: [String]?

    init(model: AppModel, page: Page, firstRun: Bool, onClose: @escaping () -> Void) {
        self.model = model
        self.firstRun = firstRun
        self.onClose = onClose
        let p = NamingPrefs.shared
        _page = State(initialValue: page)
        _style = State(initialValue: p.style)
        _plan = State(initialValue: p.plan ?? FolderPlan())
        _usePlan = State(initialValue: firstRun || p.plan != nil)
        _usesClaude = State(initialValue: firstRun ? false : p.usesClaude)
        _remembered = State(initialValue: p.learnedCount)
    }

    /// Un lavoro in corso userebbe metà nomi vecchi e metà nuovi.
    private var working: Bool { model.renamer.busy || model.organizer.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch page {
                    case .names: namesPage
                    case .folders: foldersPage
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 680, height: 620)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(page == .names ? "Come vuoi i nomi dei file?" : "In quali cartelle vuoi i tuoi file?").font(.title2.bold())
                Text(firstRun ? "Scegli adesso, puoi cambiare idea quando vuoi da Neatnik › Impostazioni."
                              : page == .names ? "Ogni sezione ha il suo formato. I file già sistemati cambiano solo se li rinomini di nuovo."
                              : "Vale per le prossime proposte di Organizza.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !firstRun {
                Picker("", selection: $page) { ForEach(Page.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }

    private var footer: some View {
        HStack {
            if !firstRun { Button("Annulla", action: onClose).keyboardShortcut(.cancelAction) }
            if firstRun && page == .folders { Button("Indietro") { page = .names } }
            Spacer()
            if working { Text("Aspetta la fine del lavoro in corso.").font(.caption).foregroundStyle(.secondary) }
            if firstRun && page == .names {
                Button("Avanti") { page = .folders }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                Button(firstRun ? "Inizia" : "Salva", action: save).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(working)
            }
        }
    }

    private func save() {
        store()
        onClose()
    }

    private func store() {
        let newPlan = usePlan ? plan : nil
        // Cartelle o aiuto diversi: la proposta già pronta in Organizza non vale più.
        let stale = newPlan != NamingPrefs.shared.plan || usesClaude != NamingPrefs.shared.usesClaude
        NamingPrefs.shared.save(style: style, plan: newPlan, usesClaude: usesClaude)
        model.renamer.style = .of(.rename)
        if firstRun { model.organizer.alsoRename = true }
        if stale { model.organizer.reset() } else { model.organizer.refreshNames() }
    }

    // MARK: Nomi

    @ViewBuilder
    private var namesPage: some View {
        if firstRun {
            NameStyleEditor(style: $style)
        } else {
            VStack(spacing: 8) { ForEach(NamingSection.allCases) { sectionRow($0) } }
        }
        if remembered > 0 {
            HStack {
                Text("Neatnik ricorda \(remembered) tue correzioni e nomi.").font(.callout).foregroundStyle(.secondary)
                Button("Dimentica tutto") { NamingPrefs.shared.forget(); remembered = 0 }.buttonStyle(.link)
            }
        }
    }

    private func sectionRow(_ s: NamingSection) -> some View {
        let keeps = s == .organize ? !model.organizer.alsoRename : NamingPrefs.shared.names(s).originale
        return VStack(alignment: .leading, spacing: 4) {
            Text(s.title).font(.headline)
            SectionNameBar(section: s, keepsNames: keeps, busy: working, before: store)
        }
    }

    // MARK: Cartelle

    @ViewBuilder
    private var foldersPage: some View {
        if !firstRun {
            Picker("Cartelle proposte", selection: $usePlan) {
                Text("Quelle automatiche di sempre").tag(false)
                Text("Le mie").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
        }
        if usePlan {
            Text("Togli la spunta a quelle che non ti servono e cambia i nomi come vuoi. Le cartelle nascono in Documenti solo quando ci va un file.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { readExisting() } label: { Label("Usa le cartelle che ho già", systemImage: "folder.badge.questionmark") }
                if let existing {
                    Text(existing.isEmpty ? "Non ho trovato cartelle in Documenti." : "Abbinate quelle con un nome chiaro. Le altre le scegli dal menu.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 8) {
                ForEach(FolderPlan.Topic.allCases) { t in topicRow(t) }
            }
        } else {
            Text("Neatnik propone le cartelle in base al tipo di file e alle parole nel nome, riusando quelle che hai già in Documenti.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Mi faccio aiutare da Claude", isOn: $usesClaude)
            Text(usesClaude ? "In Organizza e Rinomina compare il passaggio per chiedere a Claude nella chat del progetto."
                            : "Neatnik fa da solo: legge l'inizio dei documenti sul tuo Mac e ricorda le tue correzioni. Niente esce dal Mac.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func topicRow(_ t: FolderPlan.Topic) -> some View {
        let on = plan.isOn(t)
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { on }, set: { v in
                if v { plan.spenti.remove(t.rawValue) } else { plan.spenti.insert(t.rawValue) }
            }))
            .labelsHidden().toggleStyle(.checkbox)
            .disabled(t == .altro)
            Image(systemName: t.icon).frame(width: 22).foregroundStyle(on ? Color.accentColor : Color.secondary)
            TextField(t.defaultName, text: Binding(get: { plan.nomi[t.rawValue] ?? t.defaultName },
                                                   set: { plan.nomi[t.rawValue] = $0 == t.defaultName ? nil : $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 190).disabled(!on)
            if let existing, !existing.isEmpty {
                Menu("Scegli") {
                    ForEach(existing, id: \.self) { f in Button(f) { plan.nomi[t.rawValue] = f } }
                }
                .fixedSize().disabled(!on)
            }
            Text(t.hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func readExisting() {
        let names = Archive.existingTopics().keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        existing = names
        plan.match(existing: names)
    }
}

/// La scelta dello stile: quattro pronti, più ordine, parentesi e data, con l'esempio che cambia mentre si sceglie.
struct NameStyleEditor: View {
    @Binding var style: NameStyle
    @State private var dropTarget: NameStyle.Piece?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) { content }
    }

    private static let samples: [RenParts] = [
        NameStyle.sampleBill,
        NameStyle.sample("Contratto affitto", "", 2, "pdf"),
        NameStyle.sample("Foto compleanno", "Mamma", 21, "jpg"),
    ]

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Parti da uno stile").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(NameStyle.presets) { p in presetCard(p.name, p.style) }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Se vuoi, ritoccalo").font(.headline)
            HStack(spacing: 8) {
                Text("Ordine")
                ForEach(style.ordine) { p in chip(p) }
                Text("trascina i pezzi per spostarli").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Metti chi tra parentesi quadre", isOn: $style.parentesi)
            Picker("Data", selection: $style.quandoData) {
                ForEach(NameStyle.DateWhen.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).fixedSize()
            if style.quandoData != .mai {
                Picker("Scritta così", selection: $style.formatoData) {
                    ForEach(NameStyle.DateFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).fixedSize()
            } else {
                Text("Senza data, le bollette di mesi diversi hanno lo stesso nome e vengono numerate: 1, 2, 3…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Verranno così").font(.headline)
            ForEach(Self.samples.indices, id: \.self) { i in
                Label(style.compose(Self.samples[i]), systemImage: Self.samples[i].ext == "jpg" ? "photo" : "doc.text")
                    .font(.body.monospaced())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.purple.opacity(0.10)))
        .animation(.easeInOut(duration: 0.2), value: style)
    }

    private func presetCard(_ name: String, _ s: NameStyle) -> some View {
        let on = style == s
        return Button { style = s } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.purple : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).fontWeight(.semibold)
                    Text((s.example as NSString).deletingPathExtension).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.purple : Color.primary.opacity(0.1), lineWidth: on ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ p: NameStyle.Piece) -> some View {
        Label(p.label, systemImage: "line.3.horizontal")
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color.purple.opacity(dropTarget == p ? 0.35 : 0.14)))
            .contentShape(Capsule())
            .draggable(p.rawValue)
            .dropDestination(for: String.self) { items, _ in
                dropTarget = nil
                guard let moved = items.first.flatMap(NameStyle.Piece.init(rawValue:)) else { return false }
                move(moved, to: p)
                return true
            } isTargeted: { over in
                if over { dropTarget = p } else if dropTarget == p { dropTarget = nil }
            }
            .contextMenu {
                Button("Sposta a sinistra") { shift(p, by: -1) }.disabled(style.ordine.first == p)
                Button("Sposta a destra") { shift(p, by: 1) }.disabled(style.ordine.last == p)
            }
            .accessibilityAction(named: "Sposta a sinistra") { shift(p, by: -1) }
            .accessibilityAction(named: "Sposta a destra") { shift(p, by: 1) }
    }

    /// Il pezzo trascinato prende il posto di quello su cui è stato rilasciato.
    private func move(_ p: NameStyle.Piece, to target: NameStyle.Piece) {
        guard p != target, let to = style.ordine.firstIndex(of: target) else { return }
        withAnimation {
            style.ordine.removeAll { $0 == p }
            style.ordine.insert(p, at: to)
        }
    }

    private func shift(_ p: NameStyle.Piece, by delta: Int) {
        guard let i = style.ordine.firstIndex(of: p), style.ordine.indices.contains(i + delta) else { return }
        withAnimation { style.ordine.swapAt(i, i + delta) }
    }
}
