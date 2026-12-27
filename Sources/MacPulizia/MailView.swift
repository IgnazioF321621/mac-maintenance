import SwiftUI
import AppKit

/// Sezione «Mail» (2.1): legge la posta, propone le cartelle e la riordina con l'app Mail.
struct MailView: View {
    @ObservedObject var mail: MailModel
    @AppStorage(NamingPrefs.claudeKey) private var usesClaude = true
    @State private var open: Set<String> = []
    @State private var tab: Tab = .senders
    @State private var confirming = false
    @State private var undoing: MailRun?
    /// Mittente per cui si scrive una cartella nuova.
    @State private var naming: MailGroup?
    @State private var newName = ""
    @State private var changing = false
    @State private var showsMerges = false
    @State private var mergeFrom = ""
    @State private var mergeTo = ""

    enum Tab: String, CaseIterable, Identifiable {
        case senders = "Chi ti scrive di più", bulk = "Newsletter", heavy = "Mail pesanti"
        var id: String { rawValue }
    }

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                header
                InfoBox(icon: "lock.shield",
                        text: "Neatnik legge solo mittenti, oggetti, date e pesi, sempre sul Mac. Non apre il testo delle mail, non elimina e non invia nulla. A spostare le mail è l'app Mail, solo dopo la tua conferma o se attivi lo smistamento automatico, e da qui puoi annullare. Le cartelle nuove compaiono anche su iPhone e iPad.",
                        tint: .green)
                if let e = mail.error { errorBox(e) }
                if let i = mail.info { InfoBox(icon: "checkmark.circle.fill", text: i, tint: .green) }
                if mail.busy { progressBox }
                if !mail.accounts.isEmpty {
                    accountsStep
                    if mail.account != nil {
                        // Prima di riordinare: altrimenti si spostano anche le copie.
                        if !mail.copies.isEmpty && !mail.crossing { copiesBox }
                        settingsStep
                        if usesClaude { claudeStep }
                        moveStep
                        if !mail.existingFolders.isEmpty && !mail.crossing { mergeBox }
                    }
                }
            }
            .padding(.bottom, 12)
            if mail.account != nil {
                proposal
                analysis
            }
            if !mail.runs.isEmpty { history }
        }
        .confirmationDialog("Spostare \(mail.toMove) mail in \(mail.folders.count) cartelle?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Sposta le mail") { mail.move(trial: false) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Le sposta l'app Mail, poche alla volta: con molte mail può volerci parecchio. Lascia Mail aperta. Puoi fermarti e annullare quando vuoi.")
        }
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

    // MARK: Intestazione

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: SidebarItem.mail.icon).font(.system(size: 34)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 4) {
                Text("Mail").font(.title2.bold()).foregroundStyle(.white)
                Text("Riordina la posta in cartelle, una casella alla volta.").foregroundStyle(.white.opacity(0.95))
            }
            Spacer()
            if mail.phase == .moving || mail.phase == .undoing {
                Button("Fermati") { mail.stop() }.controlSize(.large)
            } else {
                Button(mail.accounts.isEmpty ? "Leggi la posta" : "Rileggi la posta") { mail.start() }
                    .controlSize(.large)
                    .disabled(mail.busy)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(SidebarItem.mail.heroGradient))
    }

    private func errorBox(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            InfoBox(icon: "exclamationmark.triangle.fill", text: text, tint: .orange)
            if mail.needsAutomation {
                Button("Apri Impostazioni") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                .buttonStyle(.borderedProminent)
            }
            if mail.needsDisk { diskHelp }
        }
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

    private var progressBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(mail.activity).font(.callout.bold()) }
            if mail.total > 0 && (mail.phase == .moving || mail.phase == .undoing) {
                ProgressView(value: Double(min(mail.done, mail.total)), total: Double(mail.total))
                Text("\(mail.done) di \(mail.total)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    // MARK: Passi

    private var accountsStep: some View {
        StepCard(n: 1, title: "Scegli la casella", note: "ognuna si riordina da sola", done: mail.account != nil) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(mail.accounts) { a in
                    Button { mail.choose(a.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.name).font(.callout.bold()).lineLimit(1)
                            Text(a.addresses.sorted().first ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(a.count) mail · circa \(Fmt.bytes(a.bytes))").font(.caption).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(mail.accountID == a.id ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(mail.accountID == a.id ? Color.accentColor : Color.primary.opacity(0.1)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(mail.busy)
                }
            }
            if mail.skipped > 0 { note("\(mail.skipped) mail sono in caselle «Sul mio Mac»: non le tocco.") }
        }
    }

    private func setting<T>(_ key: WritableKeyPath<MailModel.Settings, T>) -> Binding<T> {
        Binding(get: { mail.settings[keyPath: key] }, set: { v in mail.update { $0[keyPath: key] = v } })
    }

    /// Una frase dice che cosa succederà. Le scelte sono già pronte e si aprono solo con «Cambia».
    private var settingsStep: some View {
        StepCard(n: 2, title: "Controlla come le riordino", done: true) {
            Text(mail.summary).fixedSize(horizontal: false, vertical: true)
            if changing {
                Divider()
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
                    Toggle("Una cartella per ogni mittente", isOn: Binding(get: { mail.settings.perSender == true }, set: { mail.choosePerSender($0) }))
                    note("Come in Documenti: chi ha almeno 2 mail ha la sua cartella dentro la categoria. Le cartelle le propone Claude: prepara l'elenco al passo 3.")
                    if !mail.settings.onlyRules {
                        Toggle("Dentro anche le mail che ho inviato", isOn: Binding(get: { mail.settings.withSent == true }, set: { mail.chooseSent($0) }))
                        note("Spariscono da «Inviati», anche su iPhone e iPad, e le trovi nella cartella di chi le ha ricevute. Se i destinatari stanno in cartelle diverse, restano in «Inviati».")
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
            }
            Button(changing ? "Fatto" : "Cambia") { changing.toggle() }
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

    /// La stessa mail due volte nella stessa cartella: si mette da parte la copia, l'altra resta.
    private var copiesBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Mail doppie").font(.headline)
            Text(mail.copies.count == 1 ? "1 mail è una copia di un'altra nella stessa cartella." : "\(mail.copies.count) mail sono copie di altre nella stessa cartella.").monospacedDigit()
            ForEach(copyFolders.prefix(6), id: \.0) { f in
                HStack { Text(f.0).lineLimit(1).truncationMode(.middle); Spacer(); Text("\(f.1)").monospacedDigit() }
                    .font(.callout).foregroundStyle(.secondary)
            }
            if copyFolders.count > 6 { note("E altre \(copyFolders.count - 6) cartelle.") }
            Button(mail.nextCopies == 1 ? "Metti da parte 1 copia" : "Metti da parte \(mail.nextCopies) copie") { mail.setAsideCopies() }.buttonStyle(.borderedProminent)
            note("Vanno nella cartella «\(MailSorter.bin)» di Mail. Una resta sempre al suo posto e Neatnik non elimina nulla: le guardi e le elimini tu. Prima ne sposto poche, poi a gruppi di \(MailModel.copiesSize).")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .disabled(mail.phase != .ready)
    }

    private var copyFolders: [(String, Int)] {
        Dictionary(grouping: mail.copies, by: \.box).map { ($0.key, $0.value.count) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }

    /// Un lavoro a parte, sotto i passi: una cartella intera in un'altra.
    private var mergeBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Vuoi unire o spostare una cartella intera?").font(.headline)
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
                Button("Aggiungi") { mail.merge(mergeFrom, into: mergeTo); if mail.error == nil { mergeFrom = ""; mergeTo = "" } }
                    .disabled(mergeFrom.isEmpty || mergeTo.isEmpty)
            }
            note("Si spostano tutte le mail, anche quelle con la bandierina. La cartella vuota resta in Mail e la togli tu. Succede quando premi i pulsanti del passo «Riordina».")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .disabled(mail.busy)
    }

    private var claudeStep: some View {
        StepCard(n: 3, title: "Chiedi a Claude dove mettere ogni mittente", note: "facoltativo", done: !mail.settings.rules.isEmpty) {
            HStack {
                Button("Prepara l'elenco per Claude") { mail.export() }
                Button("Carica la proposta") { mail.importProposal() }
            }
            .disabled(mail.phase != .ready || mail.movableCount == 0)
            ChatPhrase(text: mail.chatPhrase)
            note("Claude vede i mittenti, quante mail hanno mandato e qualche oggetto. Non vede il testo delle mail.")
        }
    }

    private var moveStep: some View {
        StepCard(n: usesClaude ? 4 : 3, title: "Riordina", done: mail.settings.trialOK && mail.toMove == 0 && mail.staying.isEmpty) {
            Text("\(mail.toMove) mail in \(mail.folders.count) cartelle. \(mail.movableCount - mail.toMove) restano dove sono.").monospacedDigit()
            if !mail.missingFolders.isEmpty {
                InfoBox(icon: "folder.badge.plus",
                        text: "Mail non mi ha lasciato creare queste cartelle: \(mail.missingFolders.map { "«\($0)»" }.joined(separator: ", ")). Creale tu in Mail con Casella > Nuova casella, dentro «\(mail.target?.name ?? "")», poi premi «Rileggi la posta».",
                        tint: .orange)
            }
            HStack {
                if mail.settings.trialOK {
                    Button("Sposta tutte…") { confirming = true }.buttonStyle(.borderedProminent)
                    Button("Riprova con poche mail") { mail.move(trial: true) }
                } else {
                    Button("Fai una prova con poche mail") { mail.move(trial: true) }.buttonStyle(.borderedProminent)
                }
            }
            .disabled(mail.phase != .ready || mail.toMove == 0)
            if let r = mail.lastRun, mail.phase != .moving { lastRunBox(r) }
            if !mail.settings.trialOK {
                note("Sposto al massimo \(MailModel.trialSize) mail, poi controllo che siano arrivate. Se va tutto bene si sblocca «Sposta tutte».")
            } else {
                Divider()
                Toggle("Smista da sola la posta nuova di «\(mail.account?.name ?? "")»", isOn: setting(\.auto)).disabled(mail.busy)
                if mail.settings.auto && !mail.crossing {
                    Toggle("Anche le mail che non ho ancora letto", isOn: Binding(get: { mail.settings.autoUnread == true }, set: { v in mail.update { $0.autoUnread = v } }))
                }
                Toggle("Apri Neatnik quando accendo il Mac", isOn: Binding(get: { mail.opensAtLogin }, set: { mail.setOpensAtLogin($0) }))
                note("Ogni 15 minuti, mentre Neatnik e Mail sono aperti, con le scelte del passo 2. A Mac spento la posta aspetta e viene smistata alla riaccensione. "
                     + (mail.crossing ? "Usa solo cartelle che ci sono già." : mail.settings.autoUnread == true ? "Usa solo cartelle che ci sono già. Le mail non lette restano non lette, nella loro cartella."
                                    : "Sposta solo le mail che hai già letto, in cartelle che ci sono già."))
                if let d = mail.lastAuto { note("Ultimo passaggio: \(d.formatted(date: .omitted, time: .shortened)).") }
            }
        }
    }

    /// Che cosa ha fatto l'ultimo riordino, mail per mail.
    private func lastRunBox(_ r: MailRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ultimo riordino · \(r.date.formatted(date: .abbreviated, time: .shortened))").font(.callout.bold())
            ForEach(r.moves.prefix(10)) { moveRow($0) }
            if r.moves.count > 10 { note("E altre \(r.moves.count - 10): l'elenco completo è in fondo, in «Riordini fatti».") }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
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
        ListSectionHeader(title: "Dove andranno le mail")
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
                Text("\(count) mail").monospacedDigit().foregroundStyle(.secondary)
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
            Text("\(g.messages.count)").monospacedDigit().foregroundStyle(.secondary)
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
            .disabled(mail.busy)
        }
        .padding(.leading, 44)
        .padding(.vertical, 4)
    }

    // MARK: Analisi

    @ViewBuilder private var analysis: some View {
        ListSectionHeader(title: "Che posta hai")
        Picker("", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460).padding(.bottom, 6)
        if mail.oldUnread > 0 { note("\(mail.oldUnread) mail sono lì da più di un anno e non le hai mai aperte.") }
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
            row(s.name.isEmpty ? s.address : s.name, s.address + (s.unread > 0 ? " · \(s.unread) non lette" : ""), "\(s.count) mail · \(Fmt.bytes(s.bytes))")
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
        ListSectionHeader(title: "Riordini fatti")
        ForEach(mail.runs.prefix(30)) { r in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.accountName)\(r.auto == true ? " (automatico)" : "") · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                    Text("\(r.movedCount) mail spostate").font(.caption).foregroundStyle(.secondary)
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
