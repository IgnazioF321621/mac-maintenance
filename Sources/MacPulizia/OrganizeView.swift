import SwiftUI
import AppKit

struct OrganizeView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var org: OrganizerModel
    @State private var keyText = ""
    @State private var showKeyHelp = false

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 12) {
                hero
                InfoBox(icon: "folder.badge.gearshape",
                        text: org.unified
                        ? "Archivio unico: i file sparsi di Download, Scrivania e Documenti, e le cartelle che hai già in Download e Scrivania, finiscono tutti in Documenti, in sottocartelle per argomento (es. Casa › Bollette). Gli argomenti uguali si uniscono e nessun file viene sovrascritto. Dei file simili scegli tu quale tenere: gli altri vanno nel Cestino. Prima vedi l'anteprima, poi decidi tu, e tutto si annulla da «Cronologia e ripristino»."
                        : "Riordina i file sparsi di una sola cartella in sottocartelle per argomento: un macro-argomento (es. Lavoro) e uno più preciso (es. Clienti Rossi). Prima vedi l'anteprima, poi decidi tu. I file vengono solo spostati, mai eliminati, e ogni spostamento si annulla da «Cronologia e ripristino». Le cartelle già esistenti restano come sono.")

                HStack(spacing: 12) {
                    Picker("Cartella", selection: $org.folder) {
                        ForEach([OrgFolder.all] + OrgFolder.sources) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 470)
                    .disabled(busy)
                    Button {
                        org.collect(log: model.log)
                    } label: {
                        Label(org.phase == .idle ? "Prepara la proposta" : "Ricomincia", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    if busy {
                        ProgressView().controlSize(.small)
                        Text(org.progress).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }

                if let msg = org.message {
                    InfoBox(icon: "info.circle", text: msg, tint: msg.contains("non") ? .orange : .green)
                }
                if let r = org.lastResult {
                    InfoBox(icon: "checkmark.circle",
                            text: "Spostati \(r.moved.count) file nelle cartelle per argomento." + (org.lastTrashed > 0 ? " \(org.lastTrashed) file simili messi nel Cestino." : "") + (r.failed.isEmpty ? "" : " \(r.failed.count) lasciati dove erano. Motivi: \(Dictionary(grouping: r.failed, by: { $0.reason }).map { "\($0.key) (\($0.value.count), es. \($0.value[0].item.url.lastPathComponent))" }.sorted().joined(separator: "; ")).") + " Per annullare: «Cronologia e ripristino».",
                            tint: .green)
                }

                if org.phase != .idle && org.phase != .collecting {
                    chatBox
                    // Claude diretto dall'app (chiave API a pagamento): sospeso su richiesta di Ignazio.
                    // Il codice resta: per riattivarlo basta mettere `showAPIKeyOption = true`.
                    if Self.showAPIKeyOption { claudeBox }
                }
            }

            if org.phase != .idle && org.phase != .collecting {
                previewSection
            }
        }
        .onChange(of: org.folder) { _, _ in
            if !busy { org.files = []; org.similar = []; org.phase = .idle; org.lastResult = nil; org.message = nil }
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
        .alert(confirmTitle, isPresented: $org.showApplyConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Procedi") { org.apply(into: model) }
        } message: {
            Text(org.unified
                 ? "I file andranno in Documenti, nelle cartelle per argomento\(org.toTrash.isEmpty ? "" : ", e \(org.toTrash.count) file simili andranno nel Cestino"). Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino»."
                 : "Verranno create le sottocartelle dentro «\(org.folder.rawValue)». Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino».")
        }
    }

    // MARK: Intestazione

    private var step: Int {
        if org.phase == .idle || org.phase == .collecting { return 1 }
        if org.lastResult != nil { return 4 }
        return org.claudeUsed ? 3 : 2
    }

    private var hero: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().fill(.white.opacity(0.18)).frame(width: 58, height: 58)
                Image(systemName: "wand.and.stars").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                    .symbolEffect(.pulse, isActive: busy)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Riordino con Claude").font(.title2.bold()).foregroundStyle(.white)
                HStack(spacing: 6) {
                    heroStep(1, "Raccogli")
                    heroArrow
                    heroStep(2, "Proposta")
                    heroArrow
                    heroStep(3, "Anteprima animata")
                    heroArrow
                    heroStep(4, "Fatto")
                }
            }
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [MoveShowView.claudeOrange, Color(red: 0.80, green: 0.33, blue: 0.45)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }

    private var heroArrow: some View {
        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.white.opacity(0.6))
    }

    private func heroStep(_ n: Int, _ text: String) -> some View {
        let state = n < step ? 0 : (n == step ? 1 : 2)
        return HStack(spacing: 4) {
            Image(systemName: state == 0 ? "checkmark.circle.fill" : "\(n).circle\(state == 1 ? ".fill" : "")")
            Text(text)
        }
        .font(.caption.bold())
        .foregroundStyle(.white.opacity(state == 2 ? 0.6 : 1))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(.white.opacity(state == 1 ? 0.25 : 0.08)))
    }

    private var confirmTitle: String {
        let t = org.unified ? org.toTrash.count : 0
        return "Spostare \(org.included.count) file" + (t > 0 ? " e mettere \(t) simili nel Cestino?" : "?")
    }

    private var busy: Bool { [.collecting, .asking, .applying].contains(org.phase) }

    // MARK: Claude in chat (abbonamento)

    private var chatBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Proposta di Claude in chat (con il tuo abbonamento, gratis)", systemImage: "bubble.left.and.text.bubble.right").font(.headline)
            Text("1. Clicca «Esporta per Claude»: l'app scrive l'elenco dei file in PuliziaMac/organizza, nella tua cartella Inizio.\n2. Nella chat del progetto chiedi a Claude di preparare la proposta (la prima volta ti chiederà di collegare il Mac).\n3. Quando Claude ha finito, clicca «Importa la proposta di Claude» e controlla l'anteprima.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Toggle("Includi le prime righe dei PDF e dei file di testo (più preciso)", isOn: $org.includeExcerpt)
            HStack {
                Button {
                    org.exportForChat()
                } label: {
                    Label("Esporta per Claude", systemImage: "square.and.arrow.up")
                }
                .disabled(busy || org.files.isEmpty)
                Button {
                    org.importFromChat()
                } label: {
                    Label("Importa la proposta di Claude", systemImage: "square.and.arrow.down")
                }
                .disabled(busy || org.files.isEmpty)
                Spacer()
                Button("Apri la cartella") {
                    try? FileManager.default.createDirectory(at: ChatHandoff.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ChatHandoff.folder)
                }
                .buttonStyle(.link)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.5)))
    }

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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Anteprima: \(org.files.count - org.toTrash.count) file in \(tree.count) argomenti").font(.title3.bold())
                Spacer()
                Button {
                    org.startPreview()
                } label: {
                    Label("Guarda l'anteprima animata", systemImage: "play.circle.fill")
                }
                .controlSize(.large)
                .disabled(busy || (org.included.isEmpty && (!org.unified || org.toTrash.isEmpty)))
                .help("Mostra con un'animazione dove andrà ogni file. Non sposta niente.")
                Button {
                    org.showApplyConfirm = true
                } label: {
                    Label("Sposta \(org.included.count) file" + (org.unified && !org.toTrash.isEmpty ? " · \(org.toTrash.count) nel Cestino" : ""),
                          systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || (org.included.isEmpty && (!org.unified || org.toTrash.isEmpty)))
            }
            Text(org.claudeUsed ? "Proposta di Claude. Togli la spunta ai file che vuoi lasciare dove sono."
                                : "Proposta locale (tipo di file, parole nel nome, anno). Togli la spunta ai file che vuoi lasciare dove sono.")
                .font(.caption).foregroundStyle(.secondary)
            if org.skippedCloud + org.skippedOther > 0 {
                Text("Saltati: \(org.skippedCloud) file solo in iCloud, \(org.skippedOther) file in uso, temporanei o di sistema.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if org.unified && Archive.documentsInICloud {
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

        if org.unified && !org.dirs.isEmpty {
            dirsSection
        }
        if org.unified && !org.similar.isEmpty {
            similarSection
        }

        ForEach(tree) { node in
            let count = macroCount(node)
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text(node.macro).font(.headline)
                Text("\(count) file").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 14)
            ForEach(node.minis) { sub in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(sub.mini).font(.subheadline.bold())
                    Text("\(sub.indices.count + sub.dirIndices.count)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.leading, 22)
                .padding(.top, 6)
                ForEach(sub.dirIndices, id: \.self) { di in
                    if org.dirs.indices.contains(di) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(get: { org.dirs.indices.contains(di) && org.dirs[di].include },
                                                     set: { if org.dirs.indices.contains(di) { org.dirs[di].include = $0 } }))
                                .labelsHidden().toggleStyle(.checkbox)
                            Image(systemName: "folder.fill").foregroundStyle(.orange)
                            Text(org.dirs[di].rel).lineLimit(1).truncationMode(.middle)
                            Text("cartella intera").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(org.dirs[di].fileCount) file · \(Fmt.bytes(org.dirs[di].size))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            RevealButton(url: org.dirs[di].url)
                        }
                        .padding(.leading, 44)
                        .padding(.vertical, 2)
                    }
                }
                ForEach(sub.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { org.files.indices.contains(i) && org.files[i].include },
                                                 set: { if org.files.indices.contains(i) { org.files[i].include = $0 } }))
                            .labelsHidden().toggleStyle(.checkbox)
                        FileIcon(url: org.files[i].url)
                        Text(org.files[i].display).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.bytes(org.files[i].size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        RevealButton(url: org.files[i].url)
                    }
                    .padding(.leading, 44)
                    .padding(.vertical, 2)
                }
            }
        }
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
