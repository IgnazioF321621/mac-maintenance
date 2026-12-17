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

    static let teal = Color(red: 0.16, green: 0.55, blue: 0.62)
    static let indigo = Color(red: 0.33, green: 0.36, blue: 0.78)

    var body: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 12) {
                hero
                InfoBox(icon: "character.cursor.ibeam",
                        text: "Dà a tutti i file lo stesso tipo di nome, chiaro e ordinato. La data è quella del documento: dal nome, dai dati della foto o del PDF, altrimenti dal giorno di creazione. Prima vedi l'anteprima, poi decidi tu, e ogni nome si rimette com'era da «Cronologia e ripristino». File di sistema, app, libreria Foto, codice e cartelle di progetti non vengono mai toccati.")
                sourceRow
                if let msg = ren.message {
                    InfoBox(icon: "info.circle", text: msg, tint: msg.contains("Non") || msg.contains("non è") ? .orange : .green)
                }
                if let r = ren.lastResult {
                    InfoBox(icon: "checkmark.circle",
                            text: "Rinominati \(r.moved.count) file." + (r.failed.isEmpty ? "" : " \(r.failed.count) lasciati com'erano (es. \(r.failed[0].item.url.lastPathComponent): \(r.failed[0].reason)).") + " Per annullare: «Cronologia e ripristino».",
                            tint: .green)
                }
                if ren.phase == .ready && !ren.files.isEmpty { chatBox }
            }
            if ren.phase == .ready || ren.phase == .applying { preview }
        }
        .alert("Rinominare \(ren.toRename.count) file?", isPresented: $ren.showConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Rinomina") { ren.apply(into: model) }
        } message: {
            Text("I file restano dove sono, cambia solo il nome. Potrai rimettere i nomi di prima dalla sezione «Cronologia e ripristino».")
        }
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
                Text("Esempio: «scan0003 (1).pdf» → «\(ren.style.example)». Senza ente, niente parentesi.")
                    .font(.callout).foregroundStyle(.white.opacity(0.9))
                    .contentTransition(.interpolate)
                    .animation(.easeInOut, value: ren.style)
            }
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [Self.teal, Self.indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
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
                Label(ren.phase == .idle ? "Prepara i nuovi nomi" : "Ricomincia", systemImage: "wand.and.stars")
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

    // MARK: Claude in chat

    private var chatBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Nomi più precisi con Claude in chat (gratis, con il tuo abbonamento)", systemImage: "bubble.left.and.text.bubble.right").font(.headline)
            Text("1. Clicca «Esporta per Claude».\n2. Nella chat del progetto scrivi: «Ho esportato l'elenco da rinominare, preparami i nomi».\n3. Quando Claude ha finito, clicca «Importa i nomi di Claude» e controlla l'anteprima.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Toggle("Includi le prime righe dei PDF e dei file di testo (più preciso)", isOn: $ren.includeExcerpt)
            HStack {
                Button { ren.exportForChat() } label: { Label("Esporta per Claude", systemImage: "square.and.arrow.up") }
                    .disabled(ren.busy)
                Button { ren.importFromChat() } label: { Label("Importa i nomi di Claude", systemImage: "square.and.arrow.down") }
                    .disabled(ren.busy)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).stroke(Self.teal.opacity(0.5)))
    }

    // MARK: Anteprima

    @ViewBuilder
    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Anteprima: \(ren.toRename.count) file da rinominare").font(.title3.bold())
                    .contentTransition(.numericText())
                if ren.alreadyOK > 0 {
                    Text("· \(ren.alreadyOK) hanno già il nome giusto").foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    ren.showConfirm = true
                } label: {
                    Label("Rinomina \(ren.toRename.count) file", systemImage: "pencil.line")
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.teal)
                .disabled(ren.busy || ren.toRename.isEmpty)
            }
            Text((ren.claudeUsed ? "Descrizioni proposte da Claude. " : "Descrizioni ricavate dal nome attuale. ")
                 + "Clicca la matita per correggere descrizione, ente (all'inizio tra parentesi quadre) e la parola dopo la data (es. «saldo» per il pagamento, che così sta subito dopo la sua bolletta), togli la spunta ai file da lasciare come sono.")
                .font(.caption).foregroundStyle(.secondary)
            if ren.skippedCloud > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.down").font(.title3).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ren.skippedCloud == 1 ? "1 file è solo in iCloud" : "\(ren.skippedCloud) file sono solo in iCloud")
                            .fontWeight(.semibold)
                        Text("Per rinominarli bisogna prima scaricarli sul Mac. " + ren.cloudOnly.prefix(3).map { $0.lastPathComponent }.joined(separator: ", ")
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
                        } label: { Label("Scarica da iCloud", systemImage: "icloud.and.arrow.down") }
                        .disabled(ren.busy)
                    }
                }
                .padding(10)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if ren.skipped > 0 || ren.tooMany {
                Text("Saltati: \(ren.skipped) file di sistema, in uso, di programmi o progetti, o di tipo sconosciuto." + (ren.tooMany ? " Ci sono più di \(Renamer.maxFiles) file: scegli una cartella più piccola." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if ren.files.isEmpty && ren.phase == .ready {
                Text("Nessun file da rinominare qui. 👍").foregroundStyle(.secondary).padding(.top, 8)
            }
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
                        TextField("Dopo la data (es. saldo)", text: $editDopo)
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
