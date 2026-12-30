import SwiftUI
import AppKit

/// Sezione «Mail» (2.1): legge la posta, propone le cartelle e la riordina con l'app Mail.
struct MailView: View {
    @ObservedObject var mail: MailModel
    @AppStorage(NamingPrefs.claudeKey) private var usesClaude = true
    @State private var open: Set<String> = []
    @State private var tab: Tab = .senders
    /// Le scelte avanzate, l'elenco completo e i riordini fatti: chi non li cerca non li vede.
    @State private var options: Bool
    @State private var showsAll = false
    /// L'elenco aperto nelle opzioni: uno alla volta.
    @State private var part: Part?
    private enum Part { case folders, kinds, history }
    private func show(_ p: Part) { part = part == p ? nil : p }
    @State private var choosing = false
    @State private var undoing: MailRun?
    /// Mittente per cui si scrive una cartella nuova.
    @State private var naming: MailGroup?
    @State private var newName = ""
    @State private var showsMerges = false
    @State private var mergeFrom = ""
    @State private var mergeTo = ""

    enum Tab: String, CaseIterable, Identifiable {
        case senders = "Chi ti scrive di più", bulk = "Newsletter", heavy = "Mail pesanti"
        var id: String { rawValue }
    }

    init(mail: MailModel, options: Bool = false) {
        _mail = ObservedObject(wrappedValue: mail)
        _options = State(initialValue: options)
    }

    var body: some View {
        LazyList {
            VStack(spacing: 18) {
                if !mail.accounts.isEmpty { boxes }
                card
                if ready && !mail.folders.isEmpty { preview }
                if !mail.accounts.isEmpty && !mail.busy {
                    HStack {
                        Spacer()
                        Button(options ? "Chiudi le opzioni" : "Opzioni") { Motion.run { options.toggle() } }.buttonStyle(.link)
                    }
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .motion(value: mail.phase)
            if options && !mail.accounts.isEmpty { advanced }
        }
        .task { mail.startIfKnown() }
        .confirmationDialog("Riportare le mail dove stavano?", isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }), titleVisibility: .visible) {
            Button("Riporta le mail") { if let r = undoing { mail.undo(r) }; undoing = nil }
            Button("Annulla", role: .cancel) { undoing = nil }
        } message: {
            Text("Le cartelle create restano: se sono vuote le puoi togliere da Mail.")
        }
        .alert("In quale cartella?", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("PERSONALE/Viaggi", text: $newName)
            Button("Usa questa cartella") { if let g = naming, !newName.isEmpty { mail.assign(g.address, to: newName) }; naming = nil }
            Button("Annulla", role: .cancel) { naming = nil }
        } message: {
            Text("Per una sottocartella usa la barra, per esempio «PERSONALE/Viaggi».")
        }
    }

    // MARK: Schermata

    private var ready: Bool { mail.phase == .ready && mail.outcome == nil && mail.error == nil }

    /// «Tutte le caselle» o una sola.
    private var boxes: some View {
        VStack(spacing: 8) {
            Picker("", selection: Binding(get: { mail.accountID }, set: { mail.choose($0) })) {
                Text("Tutte le caselle").tag(String?.none)
                ForEach(mail.accounts) { Text($0.name).tag(String?.some($0.id)) }
            }
            .labelsHidden()
            .modifier(BoxPickerStyle(segmented: mail.accounts.count <= 5))
            .controlSize(.large)
            if mail.everything && !mail.busy && mail.accounts.count > 1 {
                HStack(spacing: 6) {
                    Text(exclusion).font(.callout).foregroundStyle(.secondary)
                    Button(choosing ? "Fatto" : "Cambia") { choosing.toggle() }.buttonStyle(.link)
                }
                if choosing {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(mail.accounts) { a in
                            Toggle(a.name, isOn: Binding(get: { mail.isIncluded(a) }, set: { mail.include(a, $0) }))
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                }
            }
        }
        .disabled(mail.busy)
    }

    private var exclusion: String {
        let out = mail.excluded
        if out.isEmpty { return "Metto in ordine tutte le tue caselle." }
        let names = out.map { "«\($0.name)»" }.formatted(.list(type: .and).locale(Locale(identifier: "it")))
        let chosen = out.contains { a in mail.jobs.contains { $0.account.id == a.id } }
        return (out.count == 1 ? "\(names) è esclusa" : "\(names) sono escluse") + (chosen ? ", tranne i mittenti che hai scelto tu." : ".")
    }

    /// Una cosa alla volta: che cosa succede adesso e l'unico pulsante che serve.
    @ViewBuilder private var card: some View {
        if mail.phase == .moving || mail.phase == .undoing {
            if mail.waiting {
                hero("pause", .orange, "Aspetto l'app Mail", "È rimasta indietro, quindi mi sono fermata. Riparto da sola appena ha finito: tu non devi fare niente.") {
                    bar(.orange, "\(mail.done.formatted(Self.number)) mail su \(mail.total.formatted(Self.number)) già a posto")
                    HStack {
                        Button("Riprova adesso") { mail.retry() }
                        Button("Fermati") { mail.stop() }
                    }
                    .controlSize(.large)
                }
            } else {
                hero("envelope", SidebarItem.mail.color, mail.phase == .undoing ? "Rimetto com'era" : "Sto mettendo in ordine",
                     "\(mail.done.formatted(Self.number)) mail su \(mail.total.formatted(Self.number)). Intanto puoi usare il Mac: lascia solo aperta l'app Mail.",
                     mark: .working("envelope", Double(min(mail.done, mail.total)) / Double(max(1, mail.total)))) {
                    Text(mail.activity).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Fermati") { mail.stop() }.controlSize(.large)
                }
            }
        } else if mail.phase == .reading {
            hero("envelope", SidebarItem.mail.color, "Un momento", mail.activity, mark: .working("envelope", nil)) { ProgressView().controlSize(.small) }
        } else if let e = mail.error {
            trouble(e)
        } else if let o = mail.outcome {
            finished(o)
        } else if mail.accounts.isEmpty {
            hero("envelope", SidebarItem.mail.color, "Metti in ordine la posta", "Guardo chi ti scrive e ti mostro dove andrebbe ogni mail. Leggo solo mittenti, oggetti e date, sul tuo Mac. Finché non lo dici tu non sposto niente.") {
                bigButton("Guarda la mia posta") { mail.start() }
                note("La prima volta macOS ti chiede se Neatnik può usare l'app Mail: rispondi di sì.")
            }
        } else if mail.toMove + mail.copies == 0 {
            if !mail.everything && mail.settings.onlyRules {
                hero("person.crop.circle.badge.checkmark", SidebarItem.mail.color, "Scegli chi ti riguarda", mail.summary) {
                    bigButton("Scegli i mittenti") { options = true; part = .folders; open.insert("//") }
                }
            } else {
                hero("checkmark", .green, "È già tutto in ordine", mail.info ?? "Non c'è nessuna mail da spostare.", mark: .done) {
                    autoRow
                    Button("Guarda di nuovo") { mail.start() }.controlSize(.large)
                }
            }
        } else {
            hero("envelope", SidebarItem.mail.color, title, mail.summary + doubles) {
                bigButton("Metti in ordine") { mail.tidy() }
                note("Puoi fermarti e tornare indietro quando vuoi.")
            }
            if let i = mail.info { InfoBox(icon: "checkmark.circle.fill", text: i, tint: .green) }
        }
    }

    static let number = IntegerFormatStyle<Int>(locale: Locale(identifier: "it"))

    private var title: String {
        let n = mail.toMove > 0 ? mail.toMove : mail.copies
        let what = mail.toMove > 0 ? (n == 1 ? "mail da mettere in ordine" : "mail da mettere in ordine") : (n == 1 ? "mail doppia" : "mail doppie")
        return "\(n.formatted(Self.number)) \(what)"
    }
    private var doubles: String {
        guard mail.copies > 0 else { return "" }
        return mail.copies == 1 ? " 1 mail è doppia: metto la copia in «\(MailSorter.bin)» e la guardi tu." : " \(mail.copies.formatted(Self.number)) mail sono doppie: metto le copie in «\(MailSorter.bin)» e le guardi tu."
    }

    private func finished(_ o: MailModel.Outcome) -> some View {
        var parts: [String] = []
        if o.moved > 0 { parts.append(o.moved == 1 ? "1 mail è nella sua cartella." : "\(o.moved.formatted(Self.number)) mail sono nelle loro \(o.folders) cartelle.") }
        if o.copies > 0 { parts.append(o.copies == 1 ? "1 era doppia: è in «\(MailSorter.bin)», guardala quando vuoi." : "\(o.copies.formatted(Self.number)) erano doppie: sono in «\(MailSorter.bin)», guardale quando vuoi.") }
        if o.left > 0 { parts.append(o.left == 1 ? "1 è rimasta dov'era." : "\(o.left.formatted(Self.number)) sono rimaste dov'erano.") }
        return hero(o.stopped ? "pause" : "checkmark", o.stopped ? .orange : .green, o.stopped ? "Mi sono fermata" : "Tutto in ordine", parts.joined(separator: " "), mark: o.stopped ? nil : .done) {
            if o.stopped { bigButton("Riprendi") { mail.tidy() } } else { autoRow }
            HStack(spacing: 22) {
                Button("Apri Mail") { openMail() }
                Button("Rimetti com'era") { mail.undoOutcome() }
            }
            .buttonStyle(.link)
        }
    }

    private func trouble(_ text: String) -> some View {
        hero("exclamationmark", .orange, "Non posso andare avanti", text, mark: .trouble) {
            if mail.needsAutomation {
                bigButton("Apri Impostazioni") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
            } else if mail.needsDisk { diskHelp }
            if !mail.missingFolders.isEmpty {
                note("Creale tu in Mail con Casella > Nuova casella: \(mail.missingFolders.map { "«\($0)»" }.joined(separator: ", ")).")
            }
            Button("Riprova") { if mail.halted { mail.tidy() } else { mail.start() } }.controlSize(.large)
            if mail.outcome != nil { Button("Rimetti com'era") { mail.undoOutcome() }.buttonStyle(.link) }
        }
    }

    private func openMail() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") { NSWorkspace.shared.open(u) }
    }

    private func hero<C: View>(_ icon: String, _ tint: Color, _ title: String, _ text: String, mark: StepMark? = nil, @ViewBuilder _ actions: () -> C) -> some View {
        StepHero(mark ?? .icon(icon), tint, title, text, actions: actions)
    }

    private func bigButton(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.title3.bold()).padding(.horizontal, 16).padding(.vertical, 4) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(SidebarItem.mail.color)
    }

    private func bar(_ tint: Color, _ text: String) -> some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(min(mail.done, mail.total)), total: Double(max(1, mail.total))).tint(tint)
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: 420)
    }

    private var autoRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Metti in ordine da sola la posta nuova", isOn: Binding(get: { mail.autoOn }, set: { mail.setAuto($0) })).toggleStyle(.switch)
            note("Mentre Neatnik e Mail sono aperti, nelle cartelle che ci sono già.")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    /// Le cartelle più piene; tutte, se lo chiedi.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dove andranno").font(.headline)
            VStack(spacing: 0) {
                ForEach(showsAll ? mail.folders : Array(mail.folders.sorted { $0.count > $1.count }.prefix(4))) { f in
                    let parts = f.path.split(separator: "/").map(String.init)
                    HStack(spacing: 10) {
                        Image(systemName: "folder").foregroundStyle(SidebarItem.mail.color).frame(width: 22)
                        Text(Self.plain(parts.last ?? f.path)).lineLimit(1)
                        Spacer()
                        if parts.count > 1 { Text(Self.plain(parts[parts.count - 2])).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        Text("\(f.count.formatted(Self.number)) mail").font(.callout).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .help(f.path)
                    Divider()
                }
                if mail.folders.count > 4 {
                    Button { showsAll.toggle() } label: {
                        HStack {
                            Text(showsAll ? "Mostra solo le più piene" : "Vedi tutte le \(mail.folders.count) cartelle")
                            Spacer()
                            Image(systemName: showsAll ? "chevron.up" : "chevron.down").font(.caption)
                        }
                        .foregroundStyle(SidebarItem.mail.color)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12)))
        }
    }

    /// «4. FINANZA E FISCO» → «Finanza e fisco»: qui il numero non serve.
    static func plain(_ s: String) -> String {
        guard let r = s.range(of: #"^\d+\. "#, options: .regularExpression) else { return s }
        let t = s[r.upperBound...]
        return t == t.uppercased() ? t.prefix(1) + t.dropFirst().lowercased() : String(t)
    }

    // MARK: Opzioni

    @ViewBuilder private var advanced: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let n = mail.notice { InfoBox(icon: "info.circle", text: n) }
            if mail.account != nil {
                settingsStep
                if usesClaude { claudeStep }
                if !mail.existingFolders.isEmpty && !mail.crossing { mergeBox }
            } else {
                note("Scegli una casella qui sopra per cambiare le sue scelte: dove vanno le mail, quali restano in arrivo, quali cartelle unire.")
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Apri Neatnik quando accendo il Mac", isOn: Binding(get: { mail.opensAtLogin }, set: { mail.setOpensAtLogin($0) }))
                if let d = mail.lastAuto { note("Ultimo passaggio da sola: \(d.formatted(date: .omitted, time: .shortened)).") }
                if mail.skipped > 0 { note("\(mail.skipped.formatted(Self.number)) mail sono in caselle «Sul mio Mac»: non le tocco.") }
                Button("Guarda di nuovo la posta") { mail.start() }
            }
            .disabled(mail.busy)
        }
        .padding(.bottom, 12)
        proposal
        analysis
        if !mail.runs.isEmpty { history }
    }

    /// Cosa fare quando macOS nega la lettura della posta.
    private var diskHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Safety.hasFullDiskAccess()
                 ? "L'«Accesso completo al disco» risulta attivo, ma la cartella della posta resta chiusa. Premi «Scegli la cartella Mail» e conferma."
                 : "Per Neatnik l'«Accesso completo al disco» in questo momento non è attivo, anche se nell'elenco lo vedi acceso. In quel caso togli Neatnik dall'elenco con «−», rimettilo con «+» dalla cartella Applicazioni, poi chiudi e riapri Neatnik.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Se macOS ti fa scegliere solo alcune cartelle, scegli quella di Mail.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                    .buttonStyle(.borderedProminent)
                Button("Scegli la cartella Mail") { pickMailFolder() }
            }
            Text("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)").font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    /// La finestra di scelta di macOS vale come consenso per la cartella scelta. Neatnik poi la legge soltanto.
    private func pickMailFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.directoryURL = MailIndex.mailFolder
        p.message = "Conferma la cartella «Mail», senza aprire quelle che contiene."
        p.prompt = "Usa questa cartella"
        guard p.runModal() == .OK, let u = p.url else { return }
        if u.standardizedFileURL.path == MailIndex.mailFolder.standardizedFileURL.path { mail.start() } else { mail.wrongFolder(u.lastPathComponent) }
    }

    // MARK: Scelte di una casella

    private func setting<T>(_ key: WritableKeyPath<MailModel.Settings, T>) -> Binding<T> {
        Binding(get: { mail.settings[keyPath: key] }, set: { v in mail.update { $0[keyPath: key] = v } })
    }

    private var settingsStep: some View {
        Fold("Le scelte per «\(mail.account?.name ?? "")»", icon: "slider.horizontal.3") {
                question("Dove metto le mail?") {
                    Picker("", selection: setting(\.into)) {
                        Text("Nelle cartelle di «\(mail.account?.name ?? "")»").tag(String?.none)
                        ForEach(mail.accounts.filter { $0.id != mail.accountID }) { Text("Nelle cartelle di «\($0.name)»").tag(String?.some($0.id)) }
                    }
                    if mail.crossing { note("Occuperanno spazio in «\(mail.target?.name ?? "")». Con Gmail può restarne una copia in «Tutti i messaggi».") }
                }
                question("Con quali cartelle?") {
                    Picker("", selection: setting(\.tree)) { ForEach(MailTree.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    note(mail.settings.tree.note)
                }
                if mail.crossing {
                    question("Quali mittenti?") {
                        Picker("", selection: setting(\.onlyRules)) {
                            Text("Tutti").tag(false)
                            Text("Solo quelli che scelgo io").tag(true)
                        }
                    }
                    if !mail.settings.onlyRules {
                        question("E le mail che non riconosco?") {
                            Picker("", selection: setting(\.restToTray)) {
                                Text("Restano dove sono").tag(false)
                                Text("Vanno in «\(MailSorter.tray)»").tag(true)
                            }
                        }
                    }
                }
                question("Quali mail riordino?") {
                    Picker("", selection: setting(\.scope)) { ForEach(MailScope.allCases) { Text($0.rawValue).tag($0) } }
                    if mail.settings.scope == .all { note("Le mail già in una tua cartella si spostano solo se tu, o la proposta di Claude, avete scelto una cartella per quel mittente.") }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quanto divido?").font(.callout.bold())
                    Toggle("Dividi per mittente anche le mail già in cartella", isOn: Binding(get: { mail.settings.refile == true }, set: { mail.chooseRefile($0) }))
                    note("Chi ti ha scritto almeno due volte passa dalla cartella generale a una sua. Le cartelle che hai scelto tu non cambiano.")
                    if !mail.settings.onlyRules {
                        Toggle("Dentro anche le mail che ho inviato", isOn: Binding(get: { mail.settings.withSent == true }, set: { mail.chooseSent($0) }))
                        note("Spariscono da «Inviati», anche su iPhone e iPad, e le trovi nella cartella di chi le ha ricevute. Se i destinatari stanno in cartelle diverse, restano in «Inviati».")
                    }
                    if mail.settings.auto && !mail.crossing {
                        Toggle("Smista da sola anche le mail che non ho ancora letto", isOn: Binding(get: { mail.settings.autoUnread == true }, set: { v in mail.update { $0.autoUnread = v } }))
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)
                question("Lascio in arrivo le più recenti?") {
                    Picker("", selection: setting(\.keepDays)) {
                        Text("No, le riordino tutte").tag(0)
                        Text("Sì, gli ultimi 7 giorni").tag(7)
                        Text("Sì, gli ultimi 30 giorni").tag(30)
                        Text("Sì, gli ultimi 90 giorni").tag(90)
                    }
                }
            note("Restano sempre al loro posto le mail con la bandierina, \(mail.settings.withSent == true ? "" : "quelle scritte da te, ")le bozze, l'indesiderata, il cestino e le cartelle dentro «Rate in corso».")
        }
        .disabled(mail.busy)
    }

    private func question<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.bold())
            content()
        }
        .labelsHidden()
        .frame(maxWidth: 460, alignment: .leading)
    }

    /// Un lavoro a parte, sotto i passi: una cartella intera in un'altra.
    private var mergeBox: some View {
        Fold("Unisci o sposta una cartella intera", icon: "arrow.triangle.merge") {
            note("È un lavoro a parte: serve solo se due cartelle parlano della stessa cosa.")
            if !mail.settings.merges.isEmpty {
                HStack {
                    Text(mail.settings.merges.count == 1 ? "1 cartella intera già decisa." : "\(mail.settings.merges.count) cartelle intere già decise.").font(.callout)
                    Button(showsMerges ? "Nascondi" : "Mostra") { showsMerges.toggle() }.buttonStyle(.link)
                }
            }
            ForEach(showsMerges ? mail.settings.merges : [], id: \.da) { m in
                HStack {
                    Text("\(m.da) → \(m.a)").font(.callout)
                    Button { mail.removeMerge(m) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).help("Togli")
                }
            }
            HStack {
                Picker("", selection: $mergeFrom) {
                    Text("Scegli la cartella").tag("")
                    ForEach(mail.existingFolders.filter { !MailSorter.isLocked($0) }, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 240)
                Image(systemName: "arrow.right")
                TextField("FINANZA/Banca X", text: $mergeTo).frame(maxWidth: 200)
                Button("Aggiungi") { mail.merge(mergeFrom, into: mergeTo); if mail.notice == nil { mergeFrom = ""; mergeTo = "" } }
                    .disabled(mergeFrom.isEmpty || mergeTo.isEmpty)
            }
            note("Si spostano tutte le mail, anche quelle con la bandierina. La cartella vuota resta in Mail e la togli tu. Succede quando premi «Metti in ordine».")
        }
        .disabled(mail.busy)
    }

    private var claudeStep: some View {
        Fold("Chiedi a Claude dove mettere ogni mittente", icon: "bubble.left.and.text.bubble.right", tint: MoveShowView.claudeOrange) {
            HStack {
                Button("Prepara l'elenco per Claude") { mail.export() }
                Button("Carica la proposta") { mail.importProposal() }
            }
            .disabled(mail.phase != .ready || mail.movableCount == 0)
            ChatPhrase(text: mail.chatPhrase)
            note("Claude vede i mittenti, quante mail hanno mandato e qualche oggetto. Non vede il testo delle mail.")
        }
    }

    private func moveRow(_ m: MailMove) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: m.state == .moved ? "checkmark.circle.fill" : m.state == .restored ? "arrow.uturn.backward.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(m.state == .moved ? Color.green : m.state == .restored ? Color.secondary : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(m.name ?? m.address).font(.callout.bold()).lineLimit(1).help(m.address)
                    Spacer()
                    if let d = m.arrived { Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                }
                Text(m.subject.isEmpty ? "(senza oggetto)" : m.subject).font(.callout).lineLimit(1)
                Text(m.outcome).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }

    // MARK: Proposta

    @ViewBuilder private var proposal: some View {
        FoldHeader(title: "Dove andranno le mail, mittente per mittente", icon: "folder", isOpen: part == .folders) { show(.folders) }
        if part == .folders { proposalRows }
        Divider()
    }

    @ViewBuilder private var proposalRows: some View {
        if mail.folders.isEmpty { note("Nessuna mail da spostare con queste scelte.") }
        ForEach(mail.folders) { f in
            folderRow(title: f.path, icon: f.isNew ? "folder.badge.plus" : "folder", count: f.count, badge: f.isNew ? "nuova" : nil, id: f.path)
            if open.contains(f.path) { ForEach(f.groups) { groupRow($0) } }
            RowDivider()
        }
        if mail.settings.onlyRules && !mail.staying.isEmpty { note("Apri «Restano dove sono» e premi «È mia» accanto ai mittenti che riguardano te. Tutti gli altri non si toccano.") }
        if !mail.staying.isEmpty {
            // Le barre non possono stare nel nome di una cartella: questo codice non si confonde con nessuna.
            folderRow(title: "Restano dove sono", icon: "tray", count: mail.staying.reduce(0) { $0 + $1.messages.count }, badge: nil, id: "//")
            if open.contains("//") { ForEach(mail.staying) { groupRow($0) } }
        }
    }

    private func folderRow(title: String, icon: String, count: Int, badge: String?, id: String) -> some View {
        Button {
            if open.contains(id) { open.remove(id) } else { open.insert(id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: open.contains(id) ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.secondary).frame(width: 12)
                Image(systemName: icon).frame(width: 22)
                Text(title).font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                if let badge {
                    Text(badge).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.green.opacity(0.2)))
                }
                Spacer()
                Text("\(count.formatted(Self.number)) mail").monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Le tue cartelle e quelle della proposta.
    private var choices: [String] {
        Set(mail.existingFolders + mail.folders.map(\.path)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func groupRow(_ g: MailGroup) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(g.sent ? "Inviate a \(g.address)" : g.name.isEmpty ? g.address : g.name).lineLimit(1)
                Text(g.name.isEmpty ? (g.messages.first?.subject ?? "") : g.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .help(g.messages.prefix(8).map(\.subject).joined(separator: "\n"))
            Spacer()
            Text(g.messages.count.formatted(Self.number)).monospacedDigit().foregroundStyle(.secondary)
            if g.folder.isEmpty && mail.settings.onlyRules {
                Button("È mia") { mail.claim(g) }.disabled(mail.busy)
            }
            Menu("Cambia cartella") {
                if !g.folder.isEmpty { Button("Lascia dov'è") { mail.assign(g.address, to: "") } }
                ForEach(choices.filter { $0 != g.folder }, id: \.self) { p in Button(p) { mail.assign(g.address, to: p) } }
                Divider()
                Button("Altra cartella…") { newName = ""; naming = g }
            }
            .fixedSize()
            .disabled(mail.busy || mail.everything)
        }
        .padding(.leading, 44)
        .padding(.vertical, 4)
    }

    // MARK: Analisi

    @ViewBuilder private var analysis: some View {
        FoldHeader(title: "Che posta hai", icon: "chart.bar", isOpen: part == .kinds) { show(.kinds) }
        if part == .kinds { analysisRows }
        Divider()
    }

    @ViewBuilder private var analysisRows: some View {
        Picker("", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460).padding(.bottom, 6)
        if mail.oldUnread > 0 { note("\(mail.oldUnread.formatted(Self.number)) mail sono lì da più di un anno e non le hai mai aperte.") }
        switch tab {
        case .senders: senderRows(Array(mail.senders.prefix(50)))
        case .bulk: senderRows(Array(mail.senders.filter(\.bulk).prefix(50)))
        case .heavy:
            if mail.heavy.isEmpty { note("Nessuna mail oltre 5 MB.") }
            ForEach(mail.heavy) { m in
                row(m.subject.isEmpty ? "(senza oggetto)" : m.subject, "\(m.name.isEmpty ? m.address : m.name) · \(Fmt.date(m.date))", Fmt.bytes(m.size))
            }
        }
    }

    @ViewBuilder private func senderRows(_ list: [MailSender]) -> some View {
        if list.isEmpty { note("Nessuna.") }
        ForEach(list) { s in
            row(s.name.isEmpty ? s.address : s.name, s.address + (s.unread > 0 ? " · \(s.unread.formatted(Self.number)) non lette" : ""), "\(s.count.formatted(Self.number)) mail · \(Fmt.bytes(s.bytes))")
        }
    }

    private func row(_ title: String, _ detail: String, _ value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(value).font(.callout).monospacedDigit()
        }
        .padding(.vertical, 4)
    }

    // MARK: Annulla

    @ViewBuilder private var history: some View {
        FoldHeader(title: "Riordini fatti, per tornare indietro", icon: "clock.arrow.circlepath", detail: Fmt.number(mail.runs.count), isOpen: part == .history) { show(.history) }
        ForEach(part == .history ? Array(mail.runs.prefix(30)) : []) { r in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.accountName)\(r.auto == true ? " (automatico)" : "") · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                    Text("\(r.movedCount.formatted(Self.number)) mail spostate").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(open.contains(r.id.uuidString) ? "Nascondi le mail" : "Mostra le mail") {
                    if open.contains(r.id.uuidString) { open.remove(r.id.uuidString) } else { open.insert(r.id.uuidString) }
                }
                if r.undoable.isEmpty {
                    Text("Niente da annullare").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Annulla questo riordino…") { undoing = r }.disabled(mail.busy)
                }
            }
            .padding(.vertical, 4)
            if open.contains(r.id.uuidString) { ForEach(r.moves) { moveRow($0).padding(.leading, 22).padding(.vertical, 3) } }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Poche caselle: tutte in vista. Molte: un menu, altrimenti i nomi non ci stanno.
private struct BoxPickerStyle: ViewModifier {
    let segmented: Bool
    func body(content: Content) -> some View {
        if segmented { content.pickerStyle(.segmented).fixedSize() } else { content.pickerStyle(.menu).frame(maxWidth: 260) }
    }
}
