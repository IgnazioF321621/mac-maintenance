import SwiftUI
import AppKit

struct RenameView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ren: RenameModel
    @State private var editing: Int?
    @State private var editText = ""
    @State private var editEnte = ""
    @State private var editDopo = ""
    @State private var kinds: Set<FileKind> = []
    @State private var allFolders = false
    @State private var editingFolder: Int?
    @State private var folderText = ""
    @AppStorage(NamingPrefs.claudeKey) private var usesClaude = true

    /// Il colore della sezione (come la sua icona viola nella barra laterale).
    static let teal = Color.purple
    static let indigo = Color(red: 0.33, green: 0.36, blue: 0.78)

    /// Dopo la rinomina la cartella si rilegge da sola: si resta all'ultimo passo.
    private var ready: Bool { ren.phase == .ready || ren.phase == .applying || (ren.phase == .collecting && ren.summary != nil) }

    /// Al passo «Claude» (facoltativo): falso quando lo salti o quando i nomi sono arrivati.
    @State private var asking: Bool

    init(ren: RenameModel, asking: Bool = true) {
        _ren = ObservedObject(wrappedValue: ren)
        _asking = State(initialValue: asking && !ren.claudeUsed && ren.summary == nil)
    }

    private enum Step { case folder, claude, check }
    private var step: Step { !ready ? .folder : (usesClaude && asking ? .claude : .check) }
    private var names: [String] { usesClaude ? ["Cartella", "Claude", "Controlla"] : ["Cartella", "Controlla"] }
    private var current: Int {
        if ren.summary != nil && ren.renameCount == 0 { return names.count }
        switch step { case .folder: return 0; case .claude: return 1; case .check: return names.count - 1 }
    }
    private func back(_ i: Int) {
        guard !ren.busy else { return }
        Motion.run { if i == 0 { ren.reset() } else { asking = true } }
    }

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                StepTrail(names: names, current: current, back: back)
                if !ren.zipsFound.isEmpty {
                    ZipBanner(zips: ren.zipsFound, busy: ren.busy || !ren.progress.isEmpty,
                              open: { ren.openZips(into: model) }, skip: { ren.zipsSkipped = true })
                }
                Group {
                    switch step {
                    case .folder: StepColumn { folderStep }
                    case .claude: StepColumn { claudeStep }
                    case .check: checkStep
                    }
                }
                .transition(.step)
                if let msg = ren.message {
                    InfoBox(icon: "info.circle", text: msg, tint: msg.contains("Non") || msg.contains("non è") ? .orange : .green)
                }
            }
            .motion(value: step)
            .padding(.top, 8)
            if step == .check && ren.phase == .ready { preview }
        }
        .onChange(of: ren.claudeUsed) { _, used in if used { asking = false } }
        .onChange(of: ren.sourceLabel) { _, _ in asking = true }
        .onChange(of: ren.phase) { _, p in if p == .idle { asking = true } }
        .asksNames(.rename, busy: ren.busy)
        .alert("Claude ha già preparato i nomi", isPresented: $ren.confirmReexport) {
            Button("Carica quelli pronti") { ren.importFromChat() }
            Button("Chiedi di nuovo") { ren.exportForChat() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Non li hai ancora caricati. Se chiedi di nuovo, quelli pronti vengono messi da parte e li puoi recuperare.")
        }
        .alert("Rinominare \(countText)?", isPresented: $ren.showConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Rinomina") { ren.apply(into: model) }
        } message: {
            Text("File e cartelle restano dove sono, cambia solo il nome. Potrai rimettere i nomi di prima dalla sezione «Cronologia e ripristino».")
        }
    }

    // MARK: Un passo alla volta (2.6)

    @ViewBuilder private var folderStep: some View {
        let item = SidebarItem.rename
        if ren.busy {
            StepHero(.working(item.icon, nil), item.color, "Leggo i file", "Preparo i nomi nuovi. Non cambia ancora niente.") {
                Text(ren.downloadingCloud && ren.progress.isEmpty ? "Scarico da iCloud…" : (ren.activity ?? ren.progress))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        } else {
            StepHero(.icon(item.icon), item.color, "Quale cartella rinomino?", "Per esempio «scan0003 (1).pdf» diventa «\(ren.style.example)».") {
                HStack(spacing: 10) {
                    sourcePicker
                    Button("Altra cartella o file…") { ren.chooseFolder() }
                }
                BigButton("Prepara i nomi") { ren.collect() }
                Text("Prima vedi l'anteprima: non cambia ancora niente.").font(.caption).foregroundStyle(.secondary)
            }
            DropTip(item: .rename)
            Fold("Opzioni", icon: "slider.horizontal.3") {
                Toggle("Anche le sottocartelle", isOn: $ren.recursive).disabled(ren.picked != nil)
                SectionNameBar(section: .rename, keepsNames: false, busy: ren.busy)
            }
        }
    }

    @ViewBuilder private var claudeStep: some View {
        StepHero(.icon("bubble.left.and.text.bubble.right"), MoveShowView.claudeOrange,
                 ren.exported ? "Ora scrivi a Claude" : "Vuoi l'aiuto di Claude?",
                 ren.exported ? "Copia questa frase nella chat del progetto. Quando ha finito, torna qui." : "Propone nomi più precisi leggendo l'elenco dei file. Puoi anche farne a meno.")
        VStack(alignment: .leading, spacing: 10) { chatStep }
        if !ren.exported {
            Button("Vai avanti senza Claude") { Motion.run { asking = false } }.controlSize(.large).disabled(ren.busy)
        }
        cloudLines
    }

    @ViewBuilder private var cloudLines: some View {
        if ren.downloadingCloud {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(ren.progress.isEmpty ? "Scarico da iCloud…" : ren.progress).font(.caption).foregroundStyle(.secondary)
            }
        }
        if let note = ren.cloudNote {
            Label(note, systemImage: "icloud.and.arrow.down")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var checkStep: some View {
        if ren.phase != .ready {
            StepHero(.working(SidebarItem.rename.icon, nil), SidebarItem.rename.color, "Sto rinominando", "Cambia solo il nome: i file restano dove sono.") {
                Text(ren.activity ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        } else {
            if let s = ren.summary {
                StepHero(.done, .green, "Fatto")
                WorkSummaryCard(summary: s, onClose: { Motion.run { ren.summary = nil } })
            } else if ren.renameCount == 0 {
                StepHero(.done, .green, "I nomi vanno già bene", "In «\(ren.sourceLabel)» non c'è niente da cambiare.") {
                    Button("Un'altra cartella") { back(0) }.controlSize(.large)
                }
            }
            if ren.renameCount > 0 {
                StepTitle(.rename, "\(countText) da rinominare", "In «\(ren.sourceLabel)». Togli la spunta a quelli da lasciare; con la matita correggi un nome.") {
                    Button {
                        ren.showConfirm = true
                    } label: { Label("Rinomina…", systemImage: "pencil.line").font(.headline).padding(.horizontal, 6) }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(Self.teal)
                    .disabled(ren.busy || !ren.progress.isEmpty)
                }
            }
            cloudLines
        }
    }

    @ViewBuilder
    private var chatStep: some View {
        let working = ren.busy || !ren.progress.isEmpty
        if let other = ren.wrongFolder {
            WrongFolderBanner(folder: other, open: { ren.openWrongFolder() }, dismiss: { ren.wrongFolder = nil })
        } else if ren.claudeUsed {
            Label("Nomi di Claude caricati.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            HStack {
                Button("Continua") { Motion.run { asking = false } }.buttonStyle(.borderedProminent).tint(Self.teal)
                Button("Chiedi di nuovo") { ren.exportForChat() }.disabled(working)
            }
        } else if ren.exported {
            ChatPhrase(text: ren.chatPhrase)
            HStack {
                Button {
                    ren.importFromChat()
                } label: {
                    Label("Claude ha finito: carica i nomi", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.teal)
                .disabled(working)
                Button("Lascia stare") { ren.exported = false }.buttonStyle(.link)
            }
        } else {
            HStack(spacing: 14) {
                Button {
                    ren.askClaude()
                } label: {
                    Label("Chiedi a Claude", systemImage: "bubble.left.and.text.bubble.right")
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.teal)
                .disabled(working || (ren.files.isEmpty && ren.folders.isEmpty))
                Toggle("Fagli leggere l'inizio di PDF, testi e scansioni", isOn: $ren.includeExcerpt)
                    .font(.caption)
                Spacer()
                if ren.proposalExists {
                    Button("Carica l'ultima proposta") { ren.importFromChat() }
                        .buttonStyle(.link).disabled(working)
                        .help("Claude ha già scritto dei nomi")
                }
            }
        }
        if !ren.exported && !ren.claudeUsed && ren.wrongFolder == nil && !ren.proposalExists && ren.previousProposalExists {
            Button("Recupera i nomi precedenti di Claude") { ren.importPrevious() }
                .buttonStyle(.link).font(.caption).disabled(working)
                .help("I nomi che Claude aveva preparato prima dell'ultimo «Chiedi a Claude»")
        }
        if let a = ren.activity, ren.phase != .applying {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(a).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// «12 file e 2 cartelle»
    private var countText: String {
        let f = ren.toRename.count, c = ren.foldersToRename.count
        let files = "\(Fmt.number(f)) file", dirs = c == 1 ? "1 cartella" : "\(c) cartelle"
        if c == 0 { return files }
        return f == 0 ? dirs : "\(files) e \(dirs)"
    }

    // MARK: Cartelle (1.8.0)

    @ViewBuilder
    private var foldersSection: some View {
        let changed = ren.folders.filter { $0.changed }
        let shown = allFolders ? ren.folders : changed
        if !ren.folders.isEmpty {
            Fold(changed.isEmpty ? "Cartelle: nessun nome da cambiare" : "Cartelle da rinominare", icon: "folder", tint: .accentColor,
                 detail: changed.isEmpty ? "" : Fmt.number(ren.foldersToRename.count), open: !changed.isEmpty) {
                HStack {
                    Spacer()
                    Button(allFolders ? "Mostra solo quelle da cambiare" : "Mostra tutte le cartelle (\(ren.folders.count))") {
                        allFolders.toggle()
                    }
                    .buttonStyle(.link)
                }
                Text((usesClaude ? "Claude può proporre un nome migliore anche per le cartelle; puoi anche cambiarlo tu con la matita. " : "Puoi cambiare il nome di una cartella con la matita. ")
                     + "Cambia solo il nome, la cartella resta dov'è.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(shown) { d in
                    folderRow(d)
                    RowDivider()
                }
            }
        }
    }

    private func folderRow(_ d: RenameModel.RenFolder) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { d.include }, set: { v in
                if let i = ren.folders.firstIndex(where: { $0.id == d.id }) { ren.folders[i].include = v }
            }))
            .labelsHidden()
            .disabled(!d.changed)
            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                if editingFolder == d.id {
                    HStack {
                        TextField("Nome nuovo", text: $folderText).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                        Button("OK") {
                            if let i = ren.folders.firstIndex(where: { $0.id == d.id }) {
                                let n = Renamer.cleanFolder(folderText)
                                ren.folders[i].newName = n.isEmpty ? d.name : n
                                if n != d.newName { ren.folders[i].motivo = nil }
                                ren.folders[i].include = true
                            }
                            editingFolder = nil
                        }
                        .controlSize(.small)
                        Button("Annulla") { editingFolder = nil }.controlSize(.small)
                    }
                } else if d.changed {
                    HStack(spacing: 6) {
                        Text(d.name).strikethrough().foregroundStyle(.secondary).lineLimit(1)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                        Text(d.newName).fontWeight(.semibold).lineLimit(1)
                    }
                } else {
                    Text(d.name).lineLimit(1)
                }
                Text((d.rel.isEmpty ? "La cartella scelta" : d.rel) + (d.motivo.map { " · \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button {
                folderText = d.newName
                editingFolder = d.id
            } label: { Image(systemName: "pencil") }
            .buttonStyle(.borderless)
            .help("Scrivi tu il nome nuovo della cartella")
            if d.changed {
                Button {
                    if let i = ren.folders.firstIndex(where: { $0.id == d.id }) { ren.folders[i].newName = d.name; ren.folders[i].motivo = nil }
                } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help("Lascia il nome com'è")
            }
        }
        .padding(.vertical, 4)
        .opacity(d.changed && !d.include ? 0.5 : 1)
    }

    // MARK: Scelta della cartella

    private var sourcePicker: some View {
        Picker("Cartella", selection: Binding<OrgFolder?>(
            get: { if case .folder(let f) = ren.source, ren.picked == nil { return f }; return nil },
            set: { if let f = $0 { ren.picked = nil; ren.source = .folder(f); ren.reset() } })) {
            ForEach(OrgFolder.sources) { Text($0.rawValue).tag(Optional($0)) }
            if isCustom { Text(ren.sourceLabel).tag(OrgFolder?.none) }
        }
        .labelsHidden()
        .frame(width: 220)
    }

    private var isCustom: Bool {
        if ren.picked != nil { return true }
        if case .custom = ren.source { return true }
        return false
    }

    // MARK: Anteprima

    private var previewHint: String {
        let source: String
        if ren.claudeUsed { source = "Descrizioni proposte da Claude. " }
        else if usesClaude { source = "Descrizioni ricavate dal nome attuale. " }
        else { source = "Nomi ricavati dal nome attuale e dal testo dei documenti. " }
        if !ren.style.isOriginal {
            return source + "Clicca la matita per correggere descrizione, chi e la parola in coda (es. «saldo»), togli la spunta ai file da lasciare come sono."
        }
        return source + "Clicca la matita per correggere descrizione, ente (all'inizio tra parentesi quadre) e la parola dopo la data (es. «saldo» per il pagamento, che così sta subito dopo la sua bolletta), togli la spunta ai file da lasciare come sono."
    }

    @ViewBuilder
    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if ren.alreadyOK > 0 {
                    Text("\(Fmt.number(ren.alreadyOK)) file hanno già il nome giusto.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Fold("Come funziona", icon: "questionmark.circle") {
                Text(previewHint + (usesClaude ? "" : " Le tue correzioni valgono anche la prossima volta per i file simili."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 380, alignment: .leading)
                SectionNameBar(section: .rename, keepsNames: false, busy: ren.busy)
            }
            if ren.skippedCloud > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.down").font(.title3).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ren.skippedCloud == 1 ? "1 file è solo in iCloud" : "\(ren.skippedCloud) file sono solo in iCloud")
                            .fontWeight(.semibold)
                        Text("Ho provato a scaricarli da solo ma non sono ancora arrivati. " + ren.cloudOnly.prefix(3).map { $0.lastPathComponent }.joined(separator: ", ")
                             + (ren.skippedCloud > 3 ? "…" : ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    if ren.downloadingCloud {
                        ProgressView().controlSize(.small)
                        Text("Scarico…").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button {
                            ren.downloadCloud()
                        } label: { Label("Riprova a scaricarli", systemImage: "icloud.and.arrow.down") }
                        .disabled(ren.busy)
                    }
                }
                .padding(10)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if !ren.recentFiles.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "clock.badge.exclamationmark").font(.title3).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ren.recentFiles.count == 1 ? "1 file troppo recente" : "\(ren.recentFiles.count) file troppo recenti")
                            .fontWeight(.semibold)
                        Text((ren.recentFiles.count == 1 ? "Cambiato meno di un minuto fa, forse ancora in download o aperto: per ora resta fuori. "
                                                          : "Cambiati meno di un minuto fa, forse ancora in download o aperti: per ora restano fuori. ")
                             + ren.recentFiles.prefix(3).map { "«\($0.lastPathComponent)»" }.joined(separator: ", ")
                             + (ren.recentFiles.count > 3 ? "…" : ""))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    Spacer()
                    Button {
                        ren.includeRecentFiles()
                    } label: { Label("Includi comunque", systemImage: "plus.circle") }
                    .disabled(ren.busy)
                }
                .padding(10)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if ren.skipped > 0 || ren.tooMany {
                Text("Saltati: \(ren.skipped) file di sistema, in uso, di programmi o progetti, o di tipo sconosciuto." + (ren.tooMany ? " Ci sono più di \(Renamer.maxFiles) file: scegli una cartella più piccola." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            foldersSection
        }
        .padding(.top, 16)
        .padding(.bottom, 6)

        if !ren.files.isEmpty {
            KindFilterBar(chosen: $kinds, urls: ren.files.map(\.url), visible: shownFiles.map(\.url))
                .padding(.bottom, 6)
        }

        ForEach(shownFiles) { f in
            row(f)
            RowDivider()
        }
    }

    private var shownFiles: [RenFile] {
        kinds.isEmpty ? ren.files : ren.files.filter { FileKind.matches($0.url, kinds) }
    }

    private func row(_ f: RenFile) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { f.include }, set: { ren.setInclude(f.id, $0) }))
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(ren.busy)
            FileIcon(url: f.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.rel).font(.caption).foregroundStyle(.secondary)
                    .strikethrough(!f.unchanged && f.include, color: .secondary)
                    .lineLimit(1).truncationMode(.middle)
                if editing == f.id {
                    HStack {
                        TextField("Descrizione (es. Bolletta luce)", text: $editText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { ren.setDesc(f.id, editText, ente: editEnte, dopo: editDopo); editing = nil }
                        TextField("Ente (es. Enel)", text: $editEnte)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onSubmit { ren.setDesc(f.id, editText, ente: editEnte, dopo: editDopo); editing = nil }
                        TextField(ren.style.isOriginal ? "Dopo la data (es. saldo)" : "In coda (es. saldo)", text: $editDopo)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 150)
                            .onSubmit { ren.setDesc(f.id, editText, ente: editEnte, dopo: editDopo); editing = nil }
                        Button("OK") { ren.setDesc(f.id, editText, ente: editEnte, dopo: editDopo); editing = nil }.controlSize(.small)
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: f.unchanged ? "checkmark.circle.fill" : "arrow.turn.down.right")
                            .foregroundStyle(f.unchanged ? Color.green : Self.teal)
                        Text(f.include ? f.newName : f.name)
                            .fontWeight(f.unchanged ? .regular : .semibold)
                            .lineLimit(1).truncationMode(.middle)
                            .contentTransition(.interpolate)
                        if !f.addedExt.isEmpty && f.include {
                            Text("+ .\(f.addedExt)").font(.caption2).foregroundStyle(.secondary)
                                .help("Il file non aveva l'estensione: dal contenuto è un file .\(f.addedExt), la aggiungo.")
                        }
                        if f.remembered && f.include && !f.unchanged {
                            Image(systemName: "clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary)
                                .help("Nome preso da una tua correzione precedente")
                        }
                        if f.byClaude { Image(systemName: "sparkles").foregroundStyle(MoveShowView.claudeOrange).help("Proposto da Claude") }
                    }
                }
            }
            Spacer()
            Text("data \(f.dateSource)").font(.caption2).foregroundStyle(.secondary)
            Button {
                editText = f.desc
                editEnte = f.ente
                editDopo = f.dopo
                editing = editing == f.id ? nil : f.id
            } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless)
                .help("Correggi la descrizione")
                .disabled(ren.busy)
            PreviewButton(url: f.url)
            BasketButton(url: f.url)
            RevealButton(url: f.url)
        }
        .padding(.vertical, 4)
        .opacity(f.include ? 1 : 0.55)
    }
}
