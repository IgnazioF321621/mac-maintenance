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

    private var ready: Bool { ren.phase == .ready || ren.phase == .applying }

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                hero
                if !ren.zipsFound.isEmpty {
                    ZipBanner(zips: ren.zipsFound, busy: ren.busy || !ren.progress.isEmpty,
                              open: { ren.openZips(into: model) }, skip: { ren.zipsSkipped = true })
                }
                steps
            }
            if ready { preview }
        }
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

    // MARK: I tre passi (1.10, come in Organizza)

    @ViewBuilder
    private var steps: some View {
        StepCard(n: 1, title: ready ? "Cartella" : "Scegli la cartella o i file", done: ready) {
            if ready {
                HStack(spacing: 10) {
                    Text(ren.picked != nil ? ren.sourceLabel : Fmt.shortPath(ren.root))
                        .font(.callout).lineLimit(1).truncationMode(.head)
                    Text("· \(ren.files.count) file").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    DiskMenu(item: .rename).disabled(ren.busy)
                    Button("Cambia") { ren.reset() }.disabled(ren.busy)
                }
                if ren.picked == nil {
                    Toggle("Anche le sottocartelle", isOn: Binding(get: { ren.recursive },
                                                                   set: { ren.recursive = $0; ren.collect() }))
                        .font(.callout)
                        .disabled(ren.busy)
                }
            } else {
                Text("Scegli una cartella (o trascinala qui), poi premi «Prepara i nuovi nomi». Prima di cambiare qualcosa vedrai l'anteprima.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                sourceRow
                DropTip(item: .rename)
            }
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
        if ready {
            if usesClaude {
                StepCard(n: 2, title: "Chiedi aiuto a Claude", note: "facoltativo", done: ren.claudeUsed) {
                    chatStep
                }
            }
            StepCard(n: usesClaude ? 3 : 2, title: "Controlla e rinomina", done: ren.summary != nil && ren.renameCount == 0) {
                applyStep
            }
        }
        if let msg = ren.message {
            InfoBox(icon: "info.circle", text: msg, tint: msg.contains("Non") || msg.contains("non è") ? .orange : .green)
        }
        if let s = ren.summary {
            WorkSummaryCard(summary: s, onClose: { ren.summary = nil })
        }
    }

    @ViewBuilder
    private var chatStep: some View {
        let working = ren.busy || !ren.progress.isEmpty
        if let other = ren.wrongFolder {
            WrongFolderBanner(folder: other, open: { ren.openWrongFolder() }, dismiss: { ren.wrongFolder = nil })
        } else if ren.claudeUsed {
            HStack {
                Label("Nomi di Claude caricati: li vedi qui sotto.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button("Chiedi di nuovo") { ren.exportForChat() }.buttonStyle(.link).disabled(working)
            }
            .font(.callout)
        } else if ren.exported {
            Text("Ora scrivi a Claude nella chat del progetto:").font(.callout)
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
            Text("Claude legge i nomi (e se vuoi l'inizio) dei file e propone descrizione, ente e data più precisi, anche per le cartelle. Se salti questo passo valgono i nomi automatici qui sotto.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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

    @ViewBuilder
    private var applyStep: some View {
        if ren.renameCount == 0 {
            Text(ren.files.isEmpty && ren.folders.isEmpty ? "Nessun file da rinominare qui. 👍" : "Tutti i nomi vanno già bene: non c'è niente da cambiare. 👍")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Text(applyHint)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button {
                ren.showConfirm = true
            } label: {
                Label("Rinomina \(countText)", systemImage: "pencil.line")
            }
            .buttonStyle(.borderedProminent)
            .tint(Self.teal)
            .disabled(ren.busy || !ren.progress.isEmpty)
        }
        if ren.phase == .applying, let a = ren.activity {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(a).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var applyHint: String {
        let base = "Guarda l'elenco qui sotto: a sinistra il nome di adesso, sotto quello nuovo. Con la matita correggi descrizione, ente e la parola \(ren.style.isOriginal ? "dopo la data" : "in coda"); togli la spunta ai file da lasciare come sono."
        return usesClaude ? base : base + " Le tue correzioni valgono anche la prossima volta per i file simili."
    }

    /// «12 file e 2 cartelle»
    private var countText: String {
        let f = ren.toRename.count, c = ren.foldersToRename.count
        let files = "\(f) file", dirs = c == 1 ? "1 cartella" : "\(c) cartelle"
        if c == 0 { return files }
        return f == 0 ? dirs : "\(files) e \(dirs)"
    }

    // MARK: Cartelle (1.8.0)

    @ViewBuilder
    private var foldersSection: some View {
        let changed = ren.folders.filter { $0.changed }
        let shown = allFolders ? ren.folders : changed
        if !ren.folders.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(changed.isEmpty ? "Cartelle: nessun nome da cambiare" : "Cartelle da rinominare: \(ren.foldersToRename.count)",
                          systemImage: "folder").font(.headline)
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
            .padding(.top, 12)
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

    // MARK: Intestazione

    private var hero: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().fill(.white.opacity(0.18)).frame(width: 58, height: 58)
                Image(systemName: "pencil.and.list.clipboard").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    .symbolEffect(.pulse, isActive: ren.busy)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Rinomina con un criterio unico").font(.title2.bold()).foregroundStyle(.white)
                Text("Esempio: «scan0003 (1).pdf» → «\(ren.style.example)»." + (ren.style.isOriginal ? " Senza ente, niente parentesi." : ""))
                    .font(.callout).foregroundStyle(.white.opacity(0.9))
                    .contentTransition(.interpolate)
                    .animation(.easeInOut, value: ren.style)
            }
            Spacer()
            Button { NamingCenter.shared.show(.names) } label: { Label("Cambia stile", systemImage: "slider.horizontal.3") }
                .disabled(ren.busy)
                .help("Scegli come vuoi i nomi dei file")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(SidebarItem.rename.heroGradient)
        )
    }

    // MARK: Scelta della cartella

    private var sourceRow: some View {
        HStack(spacing: 12) {
            Picker("Cartella", selection: Binding<OrgFolder?>(
                get: { if case .folder(let f) = ren.source, ren.picked == nil { return f }; return nil },
                set: { if let f = $0 { ren.picked = nil; ren.source = .folder(f); ren.reset() } })) {
                ForEach(OrgFolder.sources) { Text($0.rawValue).tag(Optional($0)) }
                if isCustom { Text(ren.sourceLabel).tag(OrgFolder?.none) }
            }
            .frame(width: 260)
            .disabled(ren.busy)
            Button("Altra cartella o file…") { ren.chooseFolder() }
                .disabled(ren.busy)
            Toggle("Anche le sottocartelle", isOn: $ren.recursive)
                .disabled(ren.busy || ren.picked != nil)
            Button {
                ren.collect()
            } label: {
                Label("Prepara i nuovi nomi", systemImage: "wand.and.stars")
            }
            .buttonStyle(.borderedProminent)
            .tint(Self.teal)
            .disabled(ren.busy)
            if ren.busy || !ren.progress.isEmpty {
                ProgressView().controlSize(.small)
                Text(ren.progress).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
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
                Text("Anteprima: \(countText) da rinominare").font(.title3.bold())
                    .contentTransition(.numericText())
                if ren.alreadyOK > 0 {
                    Text("· \(ren.alreadyOK) hanno già il nome giusto").foregroundStyle(.secondary)
                }
                Spacer()
            }
            Text(previewHint)
                .font(.caption).foregroundStyle(.secondary)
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
            if ren.files.isEmpty && ren.phase == .ready {
                Text("Nessun file da rinominare qui. 👍").foregroundStyle(.secondary).padding(.top, 8)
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
