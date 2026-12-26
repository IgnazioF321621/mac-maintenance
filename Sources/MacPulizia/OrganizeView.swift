import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Dove scegliere la cartella di arrivo: per alcuni file o per una cartella esistente spostata intera.
enum PickTarget: Identifiable {
    case files([Int])
    case dir(Int)
    var id: String {
        switch self {
        case .files(let ids): return "f" + ids.map(String.init).joined(separator: ",")
        case .dir(let id): return "d\(id)"
        }
    }
}

/// Le tre schede di Organizza: un lavoro alla volta.
enum OrgTab: String, CaseIterable, Identifiable {
    case riordina, unisci, regole
    var id: String { rawValue }
    var title: String {
        switch self {
        case .riordina: return "Riordina i file"
        case .unisci: return "Unisci cartelle doppie"
        case .regole: return "Le tue regole"
        }
    }
    var short: String {
        switch self {
        case .riordina: return "Riordina file"
        case .unisci: return "Unisci cartelle"
        case .regole: return "Regole"
        }
    }
    var icon: String {
        switch self {
        case .riordina: return "wand.and.stars"
        case .unisci: return "arrow.triangle.merge"
        case .regole: return "list.bullet.rectangle"
        }
    }
    var subtitle: String {
        switch self {
        case .riordina: return "Sposta i file sparsi in cartelle per argomento. Prima vedi l'anteprima, poi decidi tu."
        case .unisci: return "Trova in Documenti le cartelle con lo stesso argomento in posti diversi e le riunisce in una sola."
        case .regole: return "Decidi tu dove vanno certi file, per esempio «Enegan» → Bollette. Valgono ogni volta che riordini."
        }
    }
}

struct RuleDraft: Identifiable {
    let id = UUID()
    var rule: OrgRule
    var isNew: Bool
}

struct OrganizeView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var org: OrganizerModel
    @State private var keyText = ""
    @State private var showKeyHelp = false
    @State private var showPanel = true
    @State private var picking: PickTarget?
    @State private var ruleDraft: RuleDraft?
    @State private var renamingID: Int?
    @State private var renameText = ""
    @State private var dropKey: String?
    @State private var kinds: Set<FileKind> = []
    @AppStorage(NamingPrefs.claudeKey) private var usesClaude = true
    @AppStorage("organizza.scheda") private var tabRaw = OrgTab.riordina.rawValue

    /// «Unisci cartelle» funziona solo con la proposta di Claude.
    private var tabs: [OrgTab] { usesClaude ? OrgTab.allCases : [.riordina, .regole] }
    private var tab: OrgTab { OrgTab(rawValue: tabRaw).flatMap { tabs.contains($0) ? $0 : nil } ?? .riordina }

    private var ready: Bool { org.phase != .idle && org.phase != .collecting }

    var body: some View {
        HStack(spacing: 0) {
            LazyList {
                VStack(alignment: .leading, spacing: 14) {
                    hero
                    if tab == .riordina {
                        SectionNameBar(section: .organize, keepsNames: !org.alsoRename, busy: busy)
                    }
                    if tab == .riordina, !org.zipsFound.isEmpty {
                        ZipBanner(zips: org.zipsFound, busy: busy || !org.progress.isEmpty,
                                  open: { org.openZips(into: model) }, skip: { org.zipsSkipped = true })
                    }
                    switch tab {
                    case .riordina: riordinaSteps
                    case .unisci: MergeBox(merge: model.merger)
                    case .regole: rulesTab
                    }
                }

                if tab == .riordina && ready {
                    previewSection
                }
            }
            .safeAreaInset(edge: .bottom) {
                if tab == .riordina && ready && !org.selection.isEmpty { selectionBar }
            }
            if tab == .riordina && ready && showPanel {
                Divider()
                DestinationPanel(org: org, onNewRule: { newRule(for: nil) })
                    .frame(width: 240)
            }
        }
        .sheet(isPresented: Binding(get: { org.show != nil },
                                    set: { if !$0 && !(org.show?.mode == .live && org.show?.finished == false) { org.closeShow() } })) {
            if let s = org.show {
                MoveShowView(show: s,
                             onApply: s.mode == .preview ? { org.apply(into: model) } : nil,
                             onClose: { org.closeShow() })
                    .interactiveDismissDisabled(s.mode == .live)
            }
        }
        .background(
            Color.clear.sheet(item: $picking) { p in
                DestinationPicker(org: org, title: pickTitle(p)) { macro, mini in
                    switch p {
                    case .files(let ids): org.assign(ids: ids, macro: macro, mini: mini)
                    case .dir(let id): org.assignDir(id, macro: macro, mini: mini)
                    }
                }
            }
        )
        .asksNames(.organize, busy: busy)
        .background(
            Color.clear.sheet(item: $ruleDraft) { d in
                RuleEditor(org: org, rule: d.rule, isNew: d.isNew)
            }
        )
        .alert("Nome nuovo", isPresented: Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })) {
            TextField(NameStyle.of(.organize).pattern, text: $renameText)
            Button("Salva") { if let id = renamingID { org.setName(id: id, to: renameText) }; renamingID = nil }
            Button("Torna alla proposta") { if let id = renamingID { org.setName(id: id, to: "") }; renamingID = nil }
            Button("Annulla", role: .cancel) { renamingID = nil }
        } message: {
            Text("Scrivi il nome come preferisci, per esempio «\((NameStyle.of(.organize).example as NSString).deletingPathExtension)». L'estensione si aggiunge da sola.")
        }
        .alert(confirmTitle, isPresented: $org.showApplyConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Procedi") { org.apply(into: model) }
        } message: {
            Text(confirmText)
        }
    }

    private var proposalSource: String {
        if org.claudeUsed { return "Proposta di Claude" }
        return usesClaude ? "Proposta locale (tipo di file, parole nel nome, anno)"
                          : "Proposta automatica (parole nel nome, testo dei documenti, tipo di file)"
    }

    private var confirmText: String {
        let names = org.renameCount > 0 ? " \(org.renameCount) file prenderanno il nome nuovo." : ""
        if org.unified {
            return "I file andranno in Documenti, nelle cartelle per argomento\(org.toTrash.isEmpty ? "" : ", e \(org.toTrash.count) file simili andranno nel Cestino").\(names) Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino»."
        }
        return "Le sottocartelle verranno create dentro «\(org.destName)».\(names) Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino»."
    }

    private func pickTitle(_ p: PickTarget) -> String {
        switch p {
        case .files(let ids):
            if ids.count == 1, let f = org.file(id: ids[0]) { return "Dove va «\(f.name)»?" }
            return "Dove vanno questi \(ids.count) file?"
        case .dir(let id):
            return "Dove va la cartella «\(org.dirs.first { $0.id == id }?.name ?? "")»?"
        }
    }

    // MARK: Riordina: i passi

    @ViewBuilder
    private var riordinaSteps: some View {
        StepCard(n: 1, title: ready ? "Cartella" : "Scegli la cartella", done: ready) {
            if ready {
                HStack(spacing: 10) {
                    Text(org.unified ? "Download, Scrivania e Documenti → archivio Documenti" : Fmt.shortPath(org.root))
                        .font(.callout).lineLimit(1).truncationMode(.head)
                    Text("· \(org.files.count) file").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    DiskMenu(item: .organize).disabled(busy)
                    Button("Cambia") { org.reset() }.disabled(busy)
                }
                if org.tooMany {
                    Label("La cartella ha più di \(Organizer.maxFiles) file: ne ho presi solo i primi \(org.files.count). Gli altri restano dove sono. Per riordinarli tutti, scegli una sottocartella alla volta.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if org.hasSubfolders {
                    Toggle(isOn: $org.keepSubfolders) {
                        Text("Tieni le sottocartelle (anni, mesi…) quando un file cambia cartella")
                    }
                    .font(.callout)
                    .help("Esempio: «Pagamenti › Assegni › 2008 › 05_mag» spostato in «Banca › Assegni» diventa «Banca › Assegni › 2008 › 05_mag», invece di finire tutto insieme.")
                    .disabled(busy)
                }
            } else {
                sourceBar
                optionsBar
            }
            if org.fetchingCloud {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(org.progress.isEmpty ? "Scarico da iCloud…" : org.progress).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let note = org.cloudNote {
                Label(note, systemImage: "icloud.and.arrow.down")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if ready && usesClaude {
            StepCard(n: 2, title: "Chiedi aiuto a Claude", note: "facoltativo", done: org.claudeUsed) {
                chatStep
            }
        }
        if let msg = org.message {
            InfoBox(icon: "info.circle", text: msg, tint: msg.hasPrefix("Non") || msg.contains("non ha") ? .orange : .green)
        }
        if let s = org.summary {
            WorkSummaryCard(summary: s, onClose: { org.summary = nil })
        } else if let r = org.lastResult {
            InfoBox(icon: "checkmark.circle",
                    text: "Spostati \(r.moved.count) file nelle cartelle per argomento." + (org.lastTrashed > 0 ? " \(org.lastTrashed) file simili messi nel Cestino." : "") + (r.failed.isEmpty ? "" : " \(r.failed.count) lasciati dove erano. Motivi: \(Dictionary(grouping: r.failed, by: { $0.reason }).map { "\($0.key) (\($0.value.count), es. \($0.value[0].item.url.lastPathComponent))" }.sorted().joined(separator: "; ")).") + " Per annullare: «Cronologia e ripristino».",
                    tint: .green)
        }
        // Claude diretto dall'app (chiave API a pagamento): sospeso su richiesta di Ignazio.
        // Il codice resta: per riattivarlo basta mettere `showAPIKeyOption = true`.
        if ready && Self.showAPIKeyOption { claudeBox }
    }

    @ViewBuilder
    private var chatStep: some View {
        if let other = org.wrongFolder {
            WrongFolderBanner(folder: other, open: { org.openWrongFolder(log: model.log) }, dismiss: { org.wrongFolder = nil })
        } else if org.claudeUsed {
            HStack {
                Label("Proposta di Claude caricata: la vedi qui sotto.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button("Chiedi di nuovo") { org.exportForChat() }.buttonStyle(.link).disabled(busy)
            }
            .font(.callout)
        } else if org.exportedURL != nil {
            Text("Ora scrivi a Claude nella chat del progetto:").font(.callout)
            ChatPhrase(text: org.chatPhrase)
            HStack {
                Button {
                    org.importFromChat()
                } label: {
                    Label("Claude ha finito: carica la proposta", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                Button("Lascia stare") { org.exportedURL = nil }.buttonStyle(.link)
            }
        } else {
            Text("Claude guarda i nomi (e se vuoi l'inizio) dei file e propone cartelle più precise. Se salti questo passo vale la proposta automatica qui sotto.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button {
                    org.exportForChat()
                } label: {
                    Label("Chiedi a Claude", systemImage: "bubble.left.and.text.bubble.right")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || org.files.isEmpty)
                Toggle("Fagli leggere l'inizio di PDF, testi e scansioni", isOn: $org.includeExcerpt)
                    .font(.caption)
                Spacer()
                if org.proposalExists {
                    Button("Carica l'ultima proposta") { org.importFromChat() }
                        .buttonStyle(.link).disabled(busy)
                        .help("Claude ha già scritto una proposta per questa cartella")
                }
            }
        }
        if !org.progress.isEmpty && !busy {
            Text(org.progress).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Scelta della cartella

    private var sourceBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Cartella", selection: Binding<OrgFolder?>(get: { org.custom == nil ? org.folder : nil },
                                                                  set: { if let f = $0 { org.useFolder(f) } })) {
                    ForEach([OrgFolder.all] + OrgFolder.sources) { Text($0.label).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 440)
                .disabled(busy)
                Button {
                    org.chooseCustomFolder()
                } label: {
                    Label("Altra cartella…", systemImage: "folder.badge.plus")
                }
                .disabled(busy)
                .help("Scegli una cartella qualsiasi da riordinare, per esempio Documenti › \(NamingPrefs.shared.plan == nil ? "7. PERSONALE › Banche" : "Casa › Bollette")")
                Spacer(minLength: 0)
            }
            // Il menu «Dischi esterni» resta anche quando hai già scelto un'altra cartella.
            if org.custom == nil { DropTip(item: .organize) } else { DiskMenu(item: .organize).disabled(busy) }
            if let c = org.custom {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    Text(Fmt.shortPath(c)).font(.callout.bold()).lineLimit(1).truncationMode(.head)
                    if let only = org.onlyFiles {
                        Text("· solo \(only.count == 1 ? "1 file trascinato" : "\(only.count) file trascinati")")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Button {
                        org.useFolder(org.folder)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Torna alle cartelle fisse")
                    .disabled(busy)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 14) {
                    if org.onExternalDisk {
                        Label("Le cartelle per argomento nascono qui, sul disco. Tienilo collegato fino alla fine.", systemImage: "externaldrive")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Le cartelle per argomento vanno", selection: Binding(get: { org.customInside }, set: { org.customInside = $0; org.reset() })) {
                            Text("dentro questa cartella").tag(true)
                            Text("nell'archivio Documenti").tag(false)
                        }
                        .fixedSize()
                        .disabled(busy)
                    }
                    Toggle("Anche i file nelle sottocartelle", isOn: Binding(get: { org.customRecursive }, set: { org.customRecursive = $0; org.reset() }))
                        .disabled(busy || org.onlyFiles != nil)
                        .help("Prende anche i file già dentro le sottocartelle: quelli già al posto giusto restano dove sono")
                }
                .font(.callout)
            }
            HStack(spacing: 12) {
                Button {
                    org.collect(log: model.log)
                } label: {
                    Label("Prepara la proposta", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                if busy {
                    ProgressView().controlSize(.small)
                    Text(org.progress).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private var optionsBar: some View {
        HStack(spacing: 18) {
            Toggle(isOn: $org.alsoRename) {
                Label("Proponi anche il nome nuovo", systemImage: "character.cursor.ibeam")
            }
            .help("Riordino + Rinomina insieme: «\(NameStyle.of(.organize).pattern)», come nella sezione Rinomina")
            .disabled(busy)
            Button { NamingCenter.shared.show(.folders) } label: { Label("Cartelle di partenza", systemImage: "folder.badge.gearshape") }
                .buttonStyle(.link)
                .disabled(busy)
                .help("Scegli le cartelle in cui Neatnik propone di mettere i file")
            if org.usesRecent {
                Picker(selection: $org.recentDays) {
                    Text("nessuno").tag(0)
                    Text("1 giorno").tag(1)
                    Text("3 giorni").tag(3)
                    Text("7 giorni").tag(7)
                    Text("14 giorni").tag(14)
                } label: {
                    Label("Lascia i file arrivati negli ultimi", systemImage: "clock.badge")
                }
                .fixedSize()
                .disabled(busy)
                .help("I file appena scaricati o salvati restano in Download e Scrivania (come «Recenti»)")
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    // MARK: Regole personali

    private var rulesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(org.rules.isEmpty ? "Nessuna regola per ora" : (org.rules.count == 1 ? "1 regola" : "\(org.rules.count) regole"))
                    .font(.headline)
                Spacer()
                Button {
                    newRule(for: nil)
                } label: {
                    Label("Nuova regola", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            if org.rules.isEmpty {
                Text("Esempio: «il nome contiene Enegan» → \(NamingPrefs.shared.plan == nil ? "7. PERSONALE › Casa › Utenze" : "Casa › Bollette"). Puoi anche selezionare dei file nell'anteprima e cliccare «Crea una regola».")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(org.rules) { r in ruleRow(r) }
                Text("Le regole si provano dall'alto: vale la prima che va bene. Contano solo quando i file vanno nell'archivio Documenti, e vincono sulla proposta automatica\(usesClaude ? " e su quella di Claude" : "").")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private func ruleRow(_ r: OrgRule) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { r.attiva }, set: { v in var x = r; x.attiva = v; org.upsert(x) }))
                .labelsHidden().toggleStyle(.checkbox)
            Text(r.summary).lineLimit(1).truncationMode(.tail).foregroundStyle(r.attiva ? .primary : .secondary)
            Spacer()
            if ready {
                let n = org.matching(r).count
                Text(n == 1 ? "1 file" : "\(n) file").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { org.moveRule(r.id, by: -1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless).help("Più importante (le regole si provano in ordine)")
                .disabled(org.rules.first?.id == r.id)
            Button { org.moveRule(r.id, by: 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless).help("Meno importante")
                .disabled(org.rules.last?.id == r.id)
            Button { ruleDraft = RuleDraft(rule: r, isNew: false) } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help("Modifica")
            Button { org.deleteRule(r.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Elimina la regola (i file non vengono toccati)")
        }
        .font(.callout)
    }

    /// Nuova regola: vuota, oppure partendo da un file (parola del nome e cartella attuale).
    private func newRule(for f: OrgFile?) {
        if let f {
            ruleDraft = RuleDraft(rule: OrgRule(contiene: OrgRules.suggestedTerm(for: f), tipo: "", macro: f.macro, mini: f.mini,
                                                ente: f.ren?.ente ?? "", descrizione: ""), isNew: true)
        } else {
            ruleDraft = RuleDraft(rule: OrgRule(contiene: "", macro: "", mini: ""), isNew: true)
        }
    }

    // MARK: Barra della selezione

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            Text(org.selection.count == 1 ? "1 file selezionato" : "\(org.selection.count) file selezionati").font(.headline)
            Text("Trascinali su una cartella, oppure:").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button {
                picking = .files(Array(org.selection).sorted())
            } label: {
                Label("Sposta in…", systemImage: "arrowshape.turn.up.right")
            }
            .buttonStyle(.borderedProminent)
            if org.selection.count > 1 {
                CompareButton(urls: org.selection.sorted().compactMap { org.file(id: $0)?.url })
            }
            Button("Crea una regola") {
                if let id = org.selection.sorted().first { newRule(for: org.file(id: id)) }
            }
            Button("Deseleziona") { org.selection = [] }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Intestazione

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().fill(.white.opacity(0.18)).frame(width: 50, height: 50)
                    Image(systemName: tab.icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        .symbolEffect(.pulse, isActive: busy || model.merger.busy)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.title).font(.title2.bold()).foregroundStyle(.white)
                    Text(tab.subtitle).font(.callout).foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                ForEach(tabs) { t in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { tabRaw = t.rawValue }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.icon)
                            Text(t == .regole && !org.rules.isEmpty ? "\(t.short) (\(org.rules.count))" : t.short)
                        }
                        .font(.callout.bold())
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(t == tab ? Color(red: 0.62, green: 0.25, blue: 0.30) : .white)
                        .background(Capsule().fill(.white.opacity(t == tab ? 0.95 : 0.15)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || model.merger.busy)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(SidebarItem.organize.heroGradient)
        )
    }

    private var confirmTitle: String {
        let t = org.unified ? org.toTrash.count : 0
        return "Spostare \(org.included.count) file" + (t > 0 ? " e mettere \(t) simili nel Cestino?" : "?")
    }

    private var busy: Bool { org.busy }


    // MARK: Claude (chiave API)

    static let showAPIKeyOption = false

    private var claudeBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("In alternativa: Claude diretto dall'app (chiave API a pagamento)", systemImage: "sparkles").font(.headline)
            if !org.hasKey {
                Text("Per usare Claude serve una chiave API personale (si paga a consumo, pochi centesimi per centinaia di file). Si inserisce una volta sola e resta nel Portachiavi del Mac.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    SecureField("Incolla qui la chiave (inizia con sk-ant-)", text: $keyText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 380)
                    Button("Salva") { org.saveKey(keyText); keyText = "" }
                        .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(showKeyHelp ? "Nascondi istruzioni" : "Come ottengo la chiave?") { showKeyHelp.toggle() }
                        .buttonStyle(.link)
                }
                if showKeyHelp { keyHelp }
            } else {
                Text("A Claude arrivano solo nome, tipo, mese di modifica\(org.includeExcerpt ? " e le prime righe (circa 300 caratteri)" : "") di \(org.files.count) file. Mai il file intero.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button {
                        org.askClaude()
                    } label: {
                        Label("Chiedi a Claude (\(OrganizerModel.dollars(org.estimate)))", systemImage: "sparkles")
                    }
                    .disabled(busy || org.files.isEmpty)
                    Spacer()
                    if org.spent > 0 {
                        Text("Speso finora: \(OrganizerModel.dollars(org.spent))").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Rimuovi chiave") { org.forgetKey() }
                        .buttonStyle(.link)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
    }

    private var keyHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("1. Apri la console di Claude (pulsante qui sotto) e accedi o crea un account.")
            Text("2. In «Billing» aggiungi un piccolo credito, per esempio 5 $.")
            Text("3. In «API keys» clicca «Create key», dalle un nome (es. Pulizia Mac) e copiala.")
            Text("4. Torna qui, incollala nel campo sopra e clicca «Salva».")
            Text("La chiave è come una password: non condividerla. Puoi revocarla dalla console quando vuoi.")
                .foregroundStyle(.secondary)
            Button("Apri la console di Claude") {
                NSWorkspace.shared.open(URL(string: "https://platform.claude.com/settings/keys")!)
            }
        }
        .font(.callout)
    }

    // MARK: Anteprima

    @ViewBuilder
    private var previewSection: some View {
        let tree = org.tree
        let canApply = !busy && !(org.included.isEmpty && (!org.unified || org.toTrash.isEmpty))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StepBadge(n: 3, done: org.lastResult != nil)
                Text("Controlla e sposta: \(org.files.count - org.toTrash.count) file in \(tree.count) cartelle").font(.title3.bold())
                Spacer()
                Button {
                    withAnimation { showPanel.toggle() }
                } label: {
                    Label(showPanel ? "Nascondi cartelle" : "Cartelle di arrivo", systemImage: "sidebar.right")
                }
                .help("Il pannello delle cartelle di arrivo, su cui trascinare i file")
                Button {
                    org.startPreview()
                } label: {
                    Label("Anteprima animata", systemImage: "play.circle.fill")
                }
                .disabled(!canApply)
                .help("Mostra con un'animazione dove andrà ogni file. Non sposta niente.")
                Button {
                    org.showApplyConfirm = true
                } label: {
                    Label("Sposta \(org.included.count) file" + (org.unified && !org.toTrash.isEmpty ? " · \(org.toTrash.count) nel Cestino" : ""),
                          systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canApply)
            }
            Text(proposalSource
                 + (org.rules.contains { $0.attiva } && org.rulesActive ? " e delle tue regole" : "")
                 + ". Per cambiare cartella trascina il file, oppure clicca il nome per selezionarne più di uno. Togli la spunta ai file da lasciare dove sono.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if org.alreadyPlaced > 0 {
                Text("\(org.alreadyPlaced) file sono già al loro posto, con il loro nome: non verranno toccati.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if org.skippedRecent > 0 {
                Text("\(org.skippedRecent) file arrivati negli ultimi \(org.recentDays == 1 ? "giorno" : "\(org.recentDays) giorni") restano dove sono.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if org.skippedCloud + org.skippedOther > 0 {
                Text("Saltati: \(org.skippedCloud) file ancora solo in iCloud, \(org.skippedOther) file in uso, temporanei, di sistema o di progetti.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if org.rulesActive && Archive.documentsInICloud {
                Text("Documenti è sincronizzata con iCloud Drive: i file spostati lì verranno caricati su iCloud e useranno spazio iCloud.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if org.files.isEmpty {
                Text("Nessun file sparso da riordinare. 👍").foregroundStyle(.secondary).padding(.top, 8)
            }
            if org.unified {
                HStack(spacing: 6) {
                    Text("Cartelle per argomento rimaste vuote in Download o Scrivania?").font(.caption).foregroundStyle(.secondary)
                    Button("Mettile nel Cestino") { org.removeEmptyFolders(log: model.log) }
                        .controlSize(.small).disabled(busy)
                }
            }
        }
        .padding(.top, 16)

        if !org.files.isEmpty {
            KindFilterBar(chosen: $kinds, urls: org.files.map(\.url), visible: visibleURLs(tree))
                .padding(.top, 10)
        }

        if org.unified && !org.dirs.isEmpty && kinds.isEmpty {
            dirsSection
        }
        if org.unified && !org.similar.isEmpty {
            similarSection
        }

        let numbered = org.numberedNames
        ForEach(tree) { node in
            let count = macroCount(node)
            if kinds.isEmpty || node.minis.contains(where: { !visible($0).isEmpty }) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    Text(node.macro).font(.headline)
                    Text("\(count) file").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 14)
            }
            ForEach(node.minis) { sub in
                let shown = visible(sub)
                if kinds.isEmpty || !shown.isEmpty {
                    miniHeader(macro: node.macro, sub: sub)
                }
                if kinds.isEmpty {
                    ForEach(sub.dirIndices, id: \.self) { di in
                        if org.dirs.indices.contains(di) { dirRow(di) }
                    }
                }
                ForEach(shown, id: \.self) { i in
                    fileRow(i, numbered: numbered)
                }
            }
        }
    }

    /// I file di una sottocartella che passano il filtro per tipo.
    private func visible(_ sub: OrganizerModel.MiniNode) -> [Int] {
        sub.indices.filter { org.files.indices.contains($0) && FileKind.matches(org.files[$0].url, kinds) }
    }

    private func visibleURLs(_ tree: [OrganizerModel.MacroNode]) -> [URL] {
        tree.flatMap { $0.minis.flatMap { visible($0).map { org.files[$0].url } } }
    }

    private func miniHeader(macro: String, sub: OrganizerModel.MiniNode) -> some View {
        let key = macro + "\u{1}" + sub.mini
        let ids = sub.indices.filter { org.files.indices.contains($0) }.map { org.files[$0].id }
        return HStack(spacing: 8) {
            Image(systemName: dropKey == key ? "folder.fill.badge.plus" : "folder").foregroundStyle(dropKey == key ? Color.accentColor : .secondary)
            Text(sub.mini.isEmpty ? "(direttamente in \(macro))" : sub.mini).font(.subheadline.bold())
            Text("\(sub.indices.count + sub.dirIndices.count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if !ids.isEmpty {
                Button(Set(ids).isSubset(of: org.selection) ? "Deseleziona" : "Seleziona tutti") {
                    if Set(ids).isSubset(of: org.selection) { org.selection.subtract(ids) } else { org.selection.formUnion(ids) }
                }
                .buttonStyle(.link).font(.caption)
            }
        }
        .padding(.leading, 22)
        .padding(.vertical, 4)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(dropKey == key ? Color.accentColor.opacity(0.15) : .clear))
        .padding(.top, 4)
        .dropDestination(for: String.self) { items, _ in
            org.drop(items, macro: macro, mini: sub.mini)
        } isTargeted: { on in
            if on { dropKey = key } else if dropKey == key { dropKey = nil }
        }
    }

    private func dirRow(_ di: Int) -> some View {
        let d = org.dirs[di]
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { org.dirs.indices.contains(di) && org.dirs[di].include },
                                     set: { if org.dirs.indices.contains(di) { org.dirs[di].include = $0 } }))
                .labelsHidden().toggleStyle(.checkbox)
            Image(systemName: "folder.fill").foregroundStyle(.orange)
            Text(d.rel).lineLimit(1).truncationMode(.middle)
            Text("cartella intera").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text("\(d.fileCount) file · \(Fmt.bytes(d.size))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Button {
                picking = .dir(d.id)
            } label: {
                Image(systemName: "arrowshape.turn.up.right")
            }
            .buttonStyle(.borderless)
            .help("Scegli dove va questa cartella")
            RevealButton(url: d.url)
        }
        .padding(.leading, 44)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .draggable(org.dragPayload(dir: d.id)) {
            Label(d.name, systemImage: "folder.fill").padding(6).background(RoundedRectangle(cornerRadius: 6).fill(.background))
        }
    }

    private func fileRow(_ i: Int, numbered: [Int: String] = [:]) -> some View {
        let f = org.files[i]
        let selected = org.selection.contains(f.id)
        let n = selected ? org.selection.count : 1
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { org.files.indices.contains(i) && org.files[i].include },
                                     set: { if org.files.indices.contains(i) { org.files[i].include = $0 } }))
                .labelsHidden().toggleStyle(.checkbox)
            FileIcon(url: f.url)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.display).lineLimit(1).truncationMode(.middle)
                if !f.sub.isEmpty {
                    Label("dentro: " + f.sub.replacingOccurrences(of: "/", with: " › "), systemImage: "folder")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if f.renamed || numbered[f.id] != nil {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                        Text(numbered[f.id] ?? f.newName).lineLimit(1).truncationMode(.middle)
                        if f.nameEdited { Text("a mano").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                    .foregroundStyle(.green)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { org.toggleSelection(f.id) }
            if let r = f.rule { badge("regola: \(r)", .purple) }
            if f.manual { badge("a mano", .blue) }
            if f.byClaude && f.rule == nil && !f.manual { Image(systemName: "sparkles").font(.caption).foregroundStyle(.orange) }
            Spacer()
            Text(Fmt.bytes(f.size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            PreviewButton(url: f.url)
            BasketButton(url: f.url)
            Button {
                picking = .files(selected ? Array(org.selection).sorted() : [f.id])
            } label: {
                Image(systemName: "arrowshape.turn.up.right")
            }
            .buttonStyle(.borderless)
            .help("Scegli dove va")
            Menu {
                Button("Sposta in…") { picking = .files([f.id]) }
                if org.alsoRename {
                    Button("Cambia il nome…") { renameText = f.targetName; renamingID = f.id }
                }
                Button("Crea una regola da questo file…") { newRule(for: f) }
                Divider()
                Button("Mostra nel Finder") { AppModel.revealInFinder(f.url) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 40)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.16) : .clear))
        .draggable(org.dragPayload(for: f.id)) {
            Label(n == 1 ? f.name : "\(n) file", systemImage: n == 1 ? "doc.fill" : "doc.on.doc.fill")
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.2)))
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold()).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }

    private func macroCount(_ node: OrganizerModel.MacroNode) -> Int {
        var n = 0
        for m in node.minis {
            n += m.indices.count
            for di in m.dirIndices where org.dirs.indices.contains(di) { n += org.dirs[di].fileCount }
        }
        return n
    }

    // MARK: Cartelle esistenti

    @ViewBuilder
    private var dirsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cartelle che hai già in Download e Scrivania (\(org.dirs.count))").font(.title3.bold())
            Text("«Smista» manda ogni file nel suo argomento (adatto a cartelle come «Banca & Finanza»). «Intera» sposta la cartella così com'è, con le sue sottocartelle (adatto a progetti, corsi, esportazioni). Le cartelle rimaste vuote vanno nel Cestino.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 16)
        ForEach(org.dirs.indices, id: \.self) { di in
            let d = org.dirs[di]
            HStack(spacing: 8) {
                Image(systemName: d.byClaude ? "sparkles" : "folder").foregroundStyle(d.tooBig ? Color.secondary : Color.accentColor)
                Text(d.rel).lineLimit(1).truncationMode(.middle)
                Text("\(d.fileCount) file").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if d.tooBig {
                    Text("Troppi file: resta dov'è").font(.caption).foregroundStyle(.orange)
                } else {
                    if d.mode == .whole {
                        Text("→ \(d.macro) › \(d.mini)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Picker("", selection: Binding(get: { org.dirs.indices.contains(di) ? org.dirs[di].mode : .whole },
                                                  set: { if org.dirs.indices.contains(di) { org.dirs[di].mode = $0 } })) {
                        Text("Smista").tag(OrgDir.Mode.split)
                        Text("Intera").tag(OrgDir.Mode.whole)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                    .disabled(busy || !d.splittable)
                    .help(d.splittable ? "" : "Ha sottocartelle o molti file: si sposta solo intera")
                }
                RevealButton(url: d.url)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: File simili

    @ViewBuilder
    private var similarSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("File simili: scegli quale tenere (\(org.similar.count) gruppi)").font(.title3.bold())
            Text("Copie o versioni dello stesso documento. Quello scelto va nel suo argomento, gli altri vanno nel Cestino (si possono ripristinare). Se non sei sicuro, scegli «Tienili tutti».")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 16)
        ForEach(org.similar) { g in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: g.byClaude ? "sparkles" : "doc.on.doc").foregroundStyle(Color.accentColor)
                    Text(g.reason).font(.subheadline.bold()).lineLimit(2)
                    Spacer()
                    CompareButton(urls: g.members.compactMap { org.file(id: $0)?.url })
                    choice(group: g.id, keep: nil, selected: g.keep == nil, label: "Tienili tutti")
                }
                ForEach(g.members, id: \.self) { fid in
                    if let f = org.file(id: fid) {
                        HStack(spacing: 8) {
                            choice(group: g.id, keep: fid, selected: g.keep == fid, label: nil)
                            FileIcon(url: f.url)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.display).lineLimit(1).truncationMode(.middle)
                                Text("\(Fmt.bytes(f.size)) · modificato \(Fmt.date(f.modified))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if g.keep != nil && g.keep != fid {
                                Text("Cestino").font(.caption.bold()).foregroundStyle(.orange)
                            } else if g.keep == fid {
                                Text("Tieni").font(.caption.bold()).foregroundStyle(.green)
                            }
                            PreviewButton(url: f.url)
                            RevealButton(url: f.url)
                        }
                        .padding(.leading, 8)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            .padding(.top, 6)
        }
    }

    private func choice(group: Int, keep: Int?, selected: Bool, label: String?) -> some View {
        Button {
            if let gi = org.similar.firstIndex(where: { $0.id == group }) { org.similar[gi].keep = keep }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                if let label { Text(label).font(.caption) }
            }
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}
