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
                InfoBox(icon: "folder.badge.gearshape",
                        text: "Riordina i file sparsi di una cartella in sottocartelle per argomento: un macro-argomento (es. Lavoro) e uno più preciso (es. Clienti Rossi). Prima vedi l'anteprima, poi decidi tu. I file vengono solo spostati, mai eliminati, e ogni spostamento si annulla da «Cronologia e ripristino». Le cartelle già esistenti restano come sono.")

                HStack(spacing: 12) {
                    Picker("Cartella", selection: $org.folder) {
                        ForEach(OrgFolder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 330)
                    .disabled(busy)
                    Button {
                        org.collect()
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
                            text: "Spostati \(r.moved.count) file nelle nuove cartelle." + (r.failed.isEmpty ? "" : " \(r.failed.count) lasciati dove erano: \(r.failed.prefix(3).map { "\($0.item.url.lastPathComponent) (\($0.reason))" }.joined(separator: "; ")).") + " Per annullare: «Cronologia e ripristino».",
                            tint: .green)
                }

                if org.phase != .idle && org.phase != .collecting {
                    chatBox
                    claudeBox
                }
            }

            if org.phase != .idle && org.phase != .collecting {
                previewSection
            }
        }
        .onChange(of: org.folder) { _, _ in
            if !busy { org.files = []; org.phase = .idle; org.lastResult = nil; org.message = nil }
        }
        .alert("Spostare \(org.included.count) file?", isPresented: $org.showApplyConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Sposta") { org.apply(into: model) }
        } message: {
            Text("Verranno create le sottocartelle dentro «\(org.folder.rawValue)». Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino».")
        }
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
                Text("Anteprima: \(org.files.count) file in \(tree.count) argomenti").font(.title3.bold())
                Spacer()
                Button {
                    org.showApplyConfirm = true
                } label: {
                    Label("Sposta \(org.included.count) file", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || org.included.isEmpty)
            }
            Text(org.claudeUsed ? "Proposta di Claude. Togli la spunta ai file che vuoi lasciare dove sono."
                                : "Proposta locale (tipo di file, parole nel nome, anno). Togli la spunta ai file che vuoi lasciare dove sono.")
                .font(.caption).foregroundStyle(.secondary)
            if org.skippedCloud + org.skippedOther > 0 {
                Text("Saltati: \(org.skippedCloud) file solo in iCloud, \(org.skippedOther) file in uso, temporanei o di sistema.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if org.files.isEmpty {
                Text("Nessun file sparso da riordinare in questa cartella. 👍").foregroundStyle(.secondary).padding(.top, 8)
            }
        }
        .padding(.top, 16)

        ForEach(tree) { node in
            let count = node.minis.reduce(0) { $0 + $1.indices.count }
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
                    Text("\(sub.indices.count)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.leading, 22)
                .padding(.top, 6)
                ForEach(sub.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { org.files.indices.contains(i) && org.files[i].include },
                                                 set: { if org.files.indices.contains(i) { org.files[i].include = $0 } }))
                            .labelsHidden().toggleStyle(.checkbox)
                        FileIcon(url: org.files[i].url)
                        Text(org.files[i].name).lineLimit(1).truncationMode(.middle)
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
}
