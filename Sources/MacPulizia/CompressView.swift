import SwiftUI
import AVKit
import AppKit

struct CompressView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var comp: CompressModel
    @State private var showSkipped = false

    var body: some View {
        VStack(spacing: 0) {
            LazyList {
                VStack(alignment: .leading, spacing: 12) {
                    InfoBox(icon: "arrow.down.right.and.arrow.up.left",
                            text: "Riduce lo spazio di video, foto, immagini, audio, presentazioni, documenti e PDF pesanti. «Senza perdita»: il file resta identico (l'app lo controlla). «Perdita invisibile»: il file cambia, ma a occhio e orecchio non si nota. «Perdita leggera»: per file già compressi (video MP4 e dell'iPhone, foto dentro PowerPoint, Keynote e Word, PDF scansionati) si abbassa un po' la qualità; guardando da vicino si può notare, quindi lo scegli tu file per file. Prima di decidere puoi vedere un'anteprima. Ogni originale va nel Cestino e si ripristina da «Cronologia e ripristino». La libreria Foto non viene mai toccata.")
                    SectionNameBar(section: .compress, keepsNames: NamingPrefs.shared.names(.compress).originale,
                                   busy: comp.busy, preparing: comp.names.preparing)
                    controls
                    if let m = comp.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
                    if let s = comp.summary { summaryBox(s) }
                }
                if comp.phase == .ready || (comp.phase == .compressing && !comp.candidates.isEmpty) {
                    results
                }
            }
            if !comp.selected.isEmpty || comp.phase == .compressing {
                bottomBar
            }
        }
        .asksNames(.compress, busy: comp.busy)
        .alert("Comprimere \(comp.selected.count) file?", isPresented: $comp.showConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Comprimi") { comp.compress(into: model) }
        } message: {
            Text("Per ogni file l'app crea la versione compressa, la controlla e solo se è tutto a posto la mette al posto dell'originale. Gli originali vanno nel Cestino: finché non lo svuoti puoi rimettere tutto com'era da «Cronologia e ripristino». I video lunghi richiedono qualche minuto ciascuno.")
        }
        .sheet(item: $comp.preview) { state in
            CompressPreviewSheet(state: state) { comp.closePreview() }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let scope = comp.scope {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    Text("Solo in: " + scope.map { $0.lastPathComponent }.joined(separator: ", "))
                        .font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                    Button {
                        comp.clearScope()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Torna a cercare in tutto il Mac")
                    .disabled(comp.busy)
                    Spacer(minLength: 0)
                    DiskMenu(item: .compress).disabled(comp.busy)
                }
            } else {
                DropTip(item: .compress)
            }
            scanRow
        }
    }

    private var scanRow: some View {
        HStack(spacing: 12) {
            if comp.phase == .scanning {
                Button {
                    comp.cancel()
                } label: {
                    Label("Interrompi", systemImage: "stop.circle")
                }
                ProgressView().controlSize(.small)
                Text(comp.progressText).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else {
                Button {
                    comp.scan()
                } label: {
                    Label(comp.phase == .idle ? "Cerca file da comprimere" : "Cerca di nuovo", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .disabled(comp.busy)
                Text("La ricerca legge soltanto: non modifica nulla.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func summaryBox(_ s: CompressModel.Summary) -> some View {
        var text = "Compressi \(s.done) file: hai recuperato \(Fmt.bytes(s.saved))."
        if s.interrupted { text += " Interrotto prima della fine: i file non ancora fatti sono rimasti come erano." }
        if !s.failed.isEmpty {
            let list = s.failed.prefix(8).map { "• \($0.name): \($0.reason)" }.joined(separator: "\n")
            text += "\n\(s.failed.count) lasciati come erano:\n" + list + (s.failed.count > 8 ? "\n…" : "")
        }
        text += "\nPer annullare: «Cronologia e ripristino»."
        return InfoBox(icon: "checkmark.circle", text: text, tint: s.failed.isEmpty ? .green : .orange)
    }

    @ViewBuilder
    private var results: some View {
        if comp.candidates.isEmpty {
            InfoBox(icon: "checkmark.seal",
                    text: "Nessun file da comprimere: i tuoi file sono già in formati efficienti. (\(comp.filesExamined) file esaminati.)",
                    tint: .green)
                .padding(.top, 12)
        } else {
            InfoBox(icon: "chart.bar",
                    text: "Trovati \(comp.candidates.count) file che si possono comprimere. Risparmio stimato se li comprimi tutti: circa \(Fmt.bytes(comp.totalSaving)). Le stime sono prudenti: il numero vero si vede dopo. I file solo su iCloud (\(comp.cloudOnly)) non sono stati aperti.",
                    tint: .blue)
                .padding(.top, 12)
        }
        ForEach(CompKind.allCases, id: \.self) { kind in
            let items = comp.items(kind)
            if !items.isEmpty {
                Section {
                    Text(kind.explanation)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 480, alignment: .leading)
                        .padding(.bottom, 6)
                    ForEach(items) { c in
                        CompRow(comp: comp, c: c)
                        RowDivider()
                    }
                } header: {
                    HStack(spacing: 8) {
                        Label(kind.title, systemImage: kind.icon).font(.headline)
                        ModeBadge(kind: kind)
                        Text("\(items.count) file · circa \(Fmt.bytes(items.reduce(0) { $0 + $1.saving })) in meno")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Seleziona tutti") { items.forEach { comp.selected.insert($0.url) } }
                        Button("Nessuno") { items.forEach { comp.selected.remove($0.url) } }
                    }
                    .controlSize(.small)
                    .disabled(comp.busy)
                    .padding(.top, 18)
                    .padding(.bottom, 4)
                }
            }
        }
        if !comp.skipped.isEmpty {
            Button {
                showSkipped.toggle()
            } label: {
                Label("\(comp.skipped.count) file lasciati da parte (già efficienti o non adatti)",
                      systemImage: showSkipped ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            .font(.headline)
            .padding(.top, 18)
            .padding(.bottom, 6)
            if showSkipped {
                ForEach(comp.skipped.prefix(500)) { s in
                    HStack(spacing: 10) {
                        FileIcon(url: s.url)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).lineLimit(1).truncationMode(.middle)
                            Text(s.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(Fmt.bytes(s.size)).monospacedDigit()
                        RevealButton(url: s.url)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if comp.phase == .compressing {
                ProgressView(value: comp.fraction).frame(width: 160)
                Text(comp.progressText).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Interrompi") { comp.cancel() }
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                Text("\(comp.selected.count) file · \(Fmt.bytes(comp.selectedSize)) · risparmio stimato \(Fmt.bytes(comp.selectedSaving))")
                    .font(.headline)
                Spacer()
                Button("Deseleziona tutto") { comp.selected.removeAll() }
                Button {
                    comp.showConfirm = true
                } label: {
                    Label("Comprimi i selezionati…", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct ModeBadge: View {
    let kind: CompKind
    var body: some View {
        Text(kind.modeLabel)
            .font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.2)))
    }
    private var color: Color {
        switch kind.mode {
        case .lossless: return .green
        case .invisible: return .blue
        case .light: return .orange
        }
    }
}

struct CompRow: View {
    @ObservedObject var comp: CompressModel
    let c: CompCandidate
    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: comp.binding(c.url))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(comp.busy)
            FileIcon(url: c.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).lineLimit(1).truncationMode(.middle)
                if let n = comp.names.names[c.url] { NewNameLine(name: n + "." + Compressor.outputExtension(c)) }
                Text("\(c.detail) · \(c.folder)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text("\(Fmt.bytes(c.size)) → ~\(Fmt.bytes(c.estimated))")
                .monospacedDigit()
                .frame(width: 190, alignment: .trailing)
            if c.kind.isVideo || c.kind == .photo {
                Button("Anteprima") { comp.makePreview(c) }
                    .controlSize(.small)
                    .disabled(comp.busy)
                    .help("Comprime una prova e la mette accanto all'originale")
            } else {
                Color.clear.frame(width: 72, height: 1)
            }
            RevealButton(url: c.url)
        }
        .padding(.vertical, 3)
    }
}

/// Originale e versione compressa una accanto all'altra.
struct CompressPreviewSheet: View {
    let state: CompressModel.PreviewState
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Anteprima: \(state.candidate.name)").font(.title2.bold()).lineLimit(1).truncationMode(.middle)
            if let error = state.error {
                InfoBox(icon: "exclamationmark.triangle", text: "Non sono riuscito a preparare l'anteprima: \(error)", tint: .orange)
            } else if let out = state.output {
                Text(state.candidate.kind.isVideo
                     ? "Primi 15 secondi. Avvia entrambi e confronta: se non vedi differenza, la compressione fa per te."
                     : "Confronta le due foto. Con «Apri entrambe in Anteprima» puoi ingrandire i dettagli.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 16) {
                    pane(title: "Originale", subtitle: Fmt.bytes(state.candidate.size), url: state.candidate.url)
                    pane(title: "Compressa", subtitle: state.candidate.kind.isVideo
                         ? "\(Fmt.bytes(state.outputSize)) per 15 s · intero circa \(Fmt.bytes(state.candidate.estimated))"
                         : Fmt.bytes(state.outputSize), url: out)
                }
                if state.candidate.kind == .photo {
                    Button("Apri entrambe in Anteprima") {
                        NSWorkspace.shared.open([state.candidate.url, out],
                                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
                                                configuration: NSWorkspace.OpenConfiguration())
                    }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Preparo la versione compressa…")
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            }
            HStack {
                Spacer()
                Button("Chiudi") { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 980, height: 620)
    }

    @ViewBuilder
    private func pane(title: String, subtitle: String, url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            if state.candidate.kind.isVideo {
                PlayerPane(url: url).frame(height: 420)
            } else if let img = NSImage(contentsOf: url) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 420)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lettore video classico di macOS (AVPlayerView). Il VideoPlayer di SwiftUI
/// su macOS 27 chiude l'app appena viene creato, quindi non si usa.
struct PlayerPane: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
