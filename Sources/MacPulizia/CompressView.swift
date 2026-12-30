import SwiftUI
import AVKit
import AppKit

struct CompressView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var comp: CompressModel
    @State private var showSkipped = false
    /// Il gruppo aperto: uno alla volta.
    @State private var open: CompKind?

    private var color: Color { SidebarItem.compress.color }

    var body: some View {
        VStack(spacing: 0) {
            LazyList {
                if comp.phase == .ready && comp.summary == nil && !comp.candidates.isEmpty {
                    results
                } else {
                    StepColumn { step }
                        .motion(value: comp.phase)
                }
            }
            if comp.phase == .ready && comp.summary == nil && !comp.selected.isEmpty {
                bottomBar.transition(.bar)
            }
        }
        .motion(value: comp.selected.isEmpty)
        .asksNames(.compress, busy: comp.busy)
        .alert("Comprimere \(Fmt.number(comp.selected.count)) file?", isPresented: $comp.showConfirm) {
            Button("Annulla", role: .cancel) {}
            Button("Comprimi") { comp.compress(into: model) }
        } message: {
            Text("Per ogni file l'app crea la versione compressa, la controlla e solo se è tutto a posto la mette al posto dell'originale. Gli originali vanno nel Cestino: finché non lo svuoti puoi rimettere tutto com'era da «Cronologia e ripristino». I video lunghi richiedono qualche minuto ciascuno.")
        }
        .sheet(item: $comp.preview) { state in
            CompressPreviewSheet(state: state) { comp.closePreview() }
        }
    }

    /// Il passo di adesso, quando non c'è un elenco da guardare.
    @ViewBuilder private var step: some View {
        if comp.phase == .scanning {
            StepHero(.working("magnifyingglass", nil), color, "Cerco i file da comprimere", "Legge soltanto, non cambia niente.") {
                Text(comp.progressText).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button("Interrompi") { comp.cancel() }.controlSize(.large)
            }
        } else if comp.phase == .compressing {
            StepHero(.working(SidebarItem.compress.icon, comp.fraction), color, "Sto comprimendo", "Ogni file viene controllato prima di prendere il posto dell'originale. Intanto puoi usare il Mac.") {
                Text(comp.progressText).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
                Button("Interrompi") { comp.cancel() }.controlSize(.large)
            }
        } else if let s = comp.summary {
            StepHero(s.interrupted ? .icon("pause") : .done, s.interrupted ? .orange : .green,
                     s.done == 0 ? "Nessun file compresso" : "\(Fmt.bytes(s.saved)) recuperati",
                     "\(Fmt.count(s.done, "file compresso", "file compressi")). Gli originali sono nel Cestino.") {
                if comp.candidates.isEmpty {
                    BigButton("Fatto") { Motion.run { comp.summary = nil } }
                } else {
                    BigButton("Vedi gli altri file") { Motion.run { comp.summary = nil } }
                }
            }
            if !s.failed.isEmpty {
                Fold(Fmt.count(s.failed.count, "file lasciato com'era", "file lasciati com'erano"), icon: "exclamationmark.circle", tint: .orange) {
                    ForEach(Array(s.failed.prefix(50).enumerated()), id: \.offset) { _, f in
                        Text("\(f.name): \(f.reason)").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } else if comp.phase == .ready {
            StepHero(.done, .green, "Niente da comprimere", "Ho guardato \(Fmt.count(comp.filesExamined, "file", "file")): sono già in formati leggeri.") {
                Button("Cerca di nuovo") { comp.scan() }.controlSize(.large)
            }
            place
            if let m = comp.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
        } else {
            StepHero(.icon(SidebarItem.compress.icon), color, "Riduci i file pesanti", "Video, foto, presentazioni e PDF occupano meno. Scegli tu quali, dopo aver visto quanto si risparmia.") {
                BigButton(comp.scope == nil ? "Cerca nel Mac" : "Cerca qui") { comp.scan() }
                Text("Legge soltanto: non cambia nessun file.").font(.caption).foregroundStyle(.secondary)
            }
            place
            if let m = comp.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
            nameOptions
        }
    }

    private var nameOptions: some View {
        Fold("Opzioni e come funziona", icon: "slider.horizontal.3") {
            SectionNameBar(section: .compress, keepsNames: NamingPrefs.shared.names(.compress).originale,
                           busy: comp.busy, preparing: comp.names.preparing)
            Text("«Senza perdita»: il file resta identico, e l'app lo controlla. «Perdita invisibile»: a occhio e orecchio non si nota. «Perdita leggera»: per file già compressi, la qualità scende un po'. Prima di decidere puoi vedere un'anteprima. Ogni originale va nel Cestino e si ripristina da «Cronologia e ripristino». La libreria Foto non viene mai toccata.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 380, alignment: .leading)
        }
    }

    /// Dove si cerca: tutto il Mac, o solo le cartelle trascinate.
    @ViewBuilder private var place: some View {
        if let scope = comp.scope {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text("Solo in: " + scope.map { $0.lastPathComponent }.joined(separator: ", "))
                    .font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                Button("Torna a tutto il Mac") { comp.clearScope() }.buttonStyle(.link).disabled(comp.busy)
                Spacer(minLength: 0)
                DiskMenu(item: .compress).disabled(comp.busy)
            }
        } else {
            DropTip(item: .compress)
        }
    }

    @ViewBuilder
    private var results: some View {
        let kinds = CompKind.allCases.filter { !comp.items($0).isEmpty }
        VStack(alignment: .leading, spacing: 10) {
            StepTitle(.compress, "Puoi recuperare circa \(Fmt.bytes(comp.totalSaving))", "Apri un gruppo e spunta i file da comprimere.") {
                Button("Cerca di nuovo") { comp.scan() }
            }
            place
            if let m = comp.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
            nameOptions
            if comp.cloudOnly > 0 {
                Text("\(Fmt.count(comp.cloudOnly, "file è solo su iCloud", "file sono solo su iCloud")): non li ho aperti.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 8)
        ForEach(kinds, id: \.self) { kind in
            let items = comp.items(kind)
            FoldHeader(title: kind.title, icon: kind.icon, tint: color,
                       detail: "\(Fmt.number(items.count)) file · circa \(Fmt.bytes(items.reduce(0) { $0 + $1.saving })) in meno",
                       isOpen: open == kind) { open = open == kind ? nil : kind }
            if open == kind {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    ModeBadge(kind: kind)
                    Text(kind.explanation).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 300, alignment: .leading)
                    Spacer(minLength: 8)
                    Button("Scegli tutti") { comp.selected.formUnion(items.map(\.url)) }
                    Button("Nessuno") { comp.selected.subtract(items.map(\.url)) }
                }
                .controlSize(.small)
                .padding(.leading, 34).padding(.bottom, 8)
                ForEach(items) { c in
                    CompRow(comp: comp, c: c).padding(.leading, 34)
                    RowDivider()
                }
            }
            Divider()
        }
        if !comp.skipped.isEmpty {
            FoldHeader(title: "File lasciati da parte", icon: "checkmark.seal", detail: "\(Fmt.number(comp.skipped.count)) già leggeri o non adatti", isOpen: showSkipped) { showSkipped.toggle() }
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
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            Text("\(Fmt.number(comp.selected.count)) file · risparmi circa \(Fmt.bytes(comp.selectedSaving))")
                .font(.headline).monospacedDigit().rolling(comp.selected.count)
            Spacer()
            Button("Deseleziona tutto") { comp.selected.removeAll() }
            Button {
                comp.showConfirm = true
            } label: {
                Label("Comprimi…", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            .buttonStyle(.borderedProminent)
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
