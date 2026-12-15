import SwiftUI
import AppKit

/// Velocità dello spettacolo, letta anche dal lavoro in background mentre i file si spostano davvero.
final class ShowPace: @unchecked Sendable {
    private let lock = NSLock()
    private var _fast = false
    let delay: Double

    init(count: Int) {
        // Circa 20 secondi in tutto, ma mai più lento di 0,4 s o più veloce di 0,03 s a file.
        delay = min(0.4, max(0.03, 20.0 / Double(max(count, 1))))
    }

    var fast: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _fast }
        set { lock.lock(); _fast = newValue; lock.unlock() }
    }

    /// Attesa tra un file e l'altro (si chiama dal lavoro in background, mai dal thread principale).
    func wait() {
        if !fast { Thread.sleep(forTimeInterval: delay) }
    }
}

/// Lo «spettacolo» del riordino: icone che volano dalle cartelle di partenza alle cartelle per argomento.
/// In modalità anteprima non tocca nessun file; in modalità dal vivo segue gli spostamenti veri.
@MainActor
final class MoveShow: ObservableObject {
    enum Mode { case preview, live }

    struct Source: Identifiable { let id: Int; let name: String; let icon: String; var remaining: Int }
    struct Dest: Identifiable {
        let id: Int
        let name: String
        let isTrash: Bool
        let total: Int
        var count = 0
        var bump = 0
        var lastMini = ""
    }
    struct Item { let url: URL; let name: String; let source: Int; let dest: Int; let mini: String }
    struct Flight: Identifiable { let id: Int; let url: URL; let name: String; let source: Int; let dest: Int; var landed = false }

    let mode: Mode
    let byClaude: Bool
    let items: [Item]
    let pace: ShowPace
    @Published var sources: [Source]
    @Published var dests: [Dest]
    @Published var flights: [Flight] = []
    @Published var done = 0
    @Published var current = ""
    @Published var finished = false
    @Published var summary: String?
    @Published var fast = false { didSet { pace.fast = fast } }
    private var task: Task<Void, Never>?

    static let flightTime = 0.7

    init(mode: Mode, toMove: [OrgFile], toTrash: [OrgFile], unified: Bool, folder: OrgFolder, byClaude: Bool) {
        self.mode = mode
        self.byClaude = byClaude
        let srcNames: [String] = unified ? ["Download", "Scrivania", "Documenti"] : [folder.rawValue]
        let srcIcons: [String: String] = ["Download": "arrow.down.circle.fill", "Scrivania": "menubar.dock.rectangle", "Documenti": "doc.fill"]
        func sourceIndex(_ f: OrgFile) -> Int {
            guard unified else { return 0 }
            let first = f.rel.split(separator: "/").first.map(String.init) ?? ""
            return srcNames.firstIndex(of: first) ?? 2
        }
        // Argomenti in ordine di nome (come nell'anteprima), «Da smistare» in fondo, Cestino per ultimo.
        let macros = Set(toMove.map { $0.macro }).sorted { a, b in
            if a == "Da smistare" { return false }
            if b == "Da smistare" { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        var dests = macros.enumerated().map { i, m in
            Dest(id: i, name: m, isTrash: false, total: toMove.filter { $0.macro == m }.count)
        }
        if !toTrash.isEmpty { dests.append(Dest(id: dests.count, name: "Cestino", isTrash: true, total: toTrash.count)) }
        let trashIndex = dests.count - 1
        // Stesso ordine dello spostamento vero: prima i simili nel Cestino, poi gli altri.
        var items = toTrash.map { Item(url: $0.url, name: $0.name, source: sourceIndex($0), dest: trashIndex, mini: "") }
        items += toMove.map { f in
            Item(url: f.url, name: f.name, source: sourceIndex(f), dest: macros.firstIndex(of: f.macro) ?? 0, mini: f.mini)
        }
        self.items = items
        self.dests = dests
        self.sources = srcNames.enumerated().map { i, n in
            Source(id: i, name: n, icon: srcIcons[n] ?? "folder.fill", remaining: items.filter { $0.source == i }.count)
        }
        self.pace = ShowPace(count: items.count)
    }

    var total: Int { items.count }

    /// Fa partire il volo dell'elemento numero `index` (stesso ordine di `items`).
    func launch(_ index: Int) {
        guard items.indices.contains(index) else { return }
        let it = items[index]
        done = max(done, index + 1)
        current = it.name
        if sources.indices.contains(it.source) { sources[it.source].remaining = max(0, sources[it.source].remaining - 1) }
        // Quando va veloce, al massimo una dozzina di icone in volo: le altre arrivano direttamente.
        if flights.count >= (fast ? 12 : 40) {
            land(dest: it.dest, mini: it.mini)
            return
        }
        let f = Flight(id: index, url: it.url, name: it.name, source: it.source, dest: it.dest)
        flights.append(f)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: Self.flightTime, dampingFraction: 0.82)) {
                if let k = self.flights.firstIndex(where: { $0.id == index }) { self.flights[k].landed = true }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 + Self.flightTime) { [weak self] in
            guard let self else { return }
            self.flights.removeAll { $0.id == index }
            self.land(dest: it.dest, mini: it.mini)
        }
    }

    private func land(dest: Int, mini: String) {
        guard dests.indices.contains(dest) else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) {
            dests[dest].count += 1
            dests[dest].bump += 1
            if !mini.isEmpty { dests[dest].lastMini = mini }
        }
    }

    /// Anteprima: simula tutto senza toccare nessun file.
    func runPreview() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            for i in self.items.indices {
                if Task.isCancelled { return }
                self.launch(i)
                let d = self.fast ? 0.004 : self.pace.delay
                try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
            }
            try? await Task.sleep(nanoseconds: UInt64((Self.flightTime + 0.15) * 1_000_000_000))
            self.finish(summary: nil)
        }
    }

    func stop() { task?.cancel() }

    func finish(summary: String?) {
        self.summary = summary
        withAnimation(.easeOut(duration: 0.4)) { finished = true }
        current = ""
    }
}

// MARK: - Vista

struct MoveShowView: View {
    @ObservedObject var show: MoveShow
    /// Solo in anteprima: avvia lo spostamento vero.
    var onApply: (() -> Void)?
    var onClose: () -> Void
    @State private var confirm = false

    static let claudeOrange = Color(red: 0.85, green: 0.47, blue: 0.34)

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                stage(size: geo.size)
            }
            .background(
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    LinearGradient(colors: [.clear, Self.claudeOrange.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                }
            )
            footer
        }
        .frame(minWidth: 900, idealWidth: 960, minHeight: 600, idealHeight: 640)
        .alert("Spostare davvero i file?", isPresented: $confirm) {
            Button("Annulla", role: .cancel) {}
            Button("Procedi") { onApply?() }
        } message: {
            Text("Vedrai gli stessi spostamenti di questa anteprima, ma veri. Potrai rimettere tutto com'era dalla sezione «Cronologia e ripristino».")
        }
    }

    // MARK: Intestazione

    private var title: String {
        switch show.mode {
        case .preview: return show.finished ? "Ecco come sarà il tuo Mac in ordine" : "Anteprima: nessun file viene spostato"
        case .live:
            if show.finished { return "Fatto! I tuoi file sono in ordine" }
            return show.byClaude ? "Sto applicando la proposta di Claude" : "Sto riordinando i tuoi file"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: show.finished ? "checkmark.seal.fill" : (show.mode == .preview ? "eye.fill" : "sparkles"))
                    .font(.title)
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse, isActive: !show.finished)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.bold()).foregroundStyle(.white)
                    Text(show.mode == .preview
                         ? "Una simulazione di quello che farà l'app. I tuoi file restano dove sono."
                         : "Ogni spostamento è annotato e si annulla da «Cronologia e ripristino».")
                        .font(.callout).foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Text("\(show.done) / \(show.total)")
                    .font(.system(.title, design: .rounded).bold()).monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: show.done)
            }
            ProgressView(value: Double(show.done), total: Double(max(show.total, 1)))
                .tint(.white)
            Text(show.current.isEmpty ? " " : show.current)
                .font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).truncationMode(.middle)
        }
        .padding(18)
        .background(
            LinearGradient(colors: show.mode == .preview
                           ? [Color(red: 0.36, green: 0.42, blue: 0.85), Color(red: 0.55, green: 0.36, blue: 0.80)]
                           : [Self.claudeOrange, Color(red: 0.80, green: 0.33, blue: 0.45)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }

    // MARK: Scena

    private struct Layout {
        var sources: [CGPoint] = []
        var dests: [CGPoint] = []
        var tile = CGSize(width: 150, height: 110)
    }

    private func layout(_ size: CGSize) -> Layout {
        var l = Layout()
        let left: CGFloat = 230
        let ns = max(show.sources.count, 1)
        for i in 0..<show.sources.count {
            l.sources.append(CGPoint(x: left / 2 + 6, y: size.height * (CGFloat(i) + 0.5) / CGFloat(ns)))
        }
        let n = max(show.dests.count, 1)
        let areaW = max(size.width - left - 20, 200), areaH = max(size.height - 20, 200)
        var cols = 1
        while cols < n {
            let rows = Int(ceil(Double(n) / Double(cols)))
            if areaW / CGFloat(cols) / (areaH / CGFloat(rows)) < 1.6 { break }
            cols += 1
        }
        let rows = Int(ceil(Double(n) / Double(cols)))
        let cw = areaW / CGFloat(cols), ch = areaH / CGFloat(rows)
        l.tile = CGSize(width: min(170, cw - 14), height: min(120, ch - 12))
        for i in 0..<show.dests.count {
            let r = i / cols, c = i % cols
            l.dests.append(CGPoint(x: left + cw * (CGFloat(c) + 0.5), y: 10 + ch * (CGFloat(r) + 0.5)))
        }
        return l
    }

    @ViewBuilder
    private func stage(size: CGSize) -> some View {
        let l = layout(size)
        ZStack {
            // Linea di separazione tra partenze e arrivi.
            Rectangle().fill(Color.secondary.opacity(0.15)).frame(width: 1, height: size.height - 40)
                .position(x: 224, y: size.height / 2)
            ForEach(show.sources) { s in
                SourceCard(source: s)
                    .position(l.sources[s.id])
            }
            ForEach(show.dests) { d in
                DestTile(dest: d, size: l.tile, color: color(d))
                    .position(l.dests[d.id])
            }
            ForEach(show.flights) { f in
                FlyingFile(flight: f)
                    .position(f.landed ? l.dests[min(f.dest, l.dests.count - 1)] : l.sources[min(f.source, l.sources.count - 1)])
                    .zIndex(10)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func color(_ d: MoveShow.Dest) -> Color {
        if d.isTrash { return .gray }
        let n = max(show.dests.filter { !$0.isTrash }.count, 1)
        return Color(hue: 0.02 + 0.9 * Double(d.id) / Double(n), saturation: 0.55, brightness: 0.88)
    }

    // MARK: Piede

    private var footer: some View {
        HStack(spacing: 12) {
            if let s = show.summary {
                Label(s, systemImage: "checkmark.circle.fill").foregroundStyle(.green).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !show.finished {
                Toggle("Vai veloce", isOn: $show.fast).toggleStyle(.switch).controlSize(.small)
            }
            Spacer()
            if show.mode == .preview {
                if !show.finished {
                    Button("Salta l'animazione") { show.fast = true }
                }
                Button("Chiudi") { show.stop(); onClose() }
                    .keyboardShortcut(.cancelAction)
                if onApply != nil {
                    Button {
                        confirm = true
                    } label: {
                        Label("Fallo davvero", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Self.claudeOrange)
                }
            } else if show.finished {
                Button("Apri Documenti") { NSWorkspace.shared.open(OrgFolder.documents.url) }
                Button("Chiudi") { onClose() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Text("Non chiudere l'app finché non ha finito.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.bar)
    }
}

private struct SourceCard: View {
    let source: MoveShow.Source
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(.background)
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                    .frame(width: 84, height: 70)
                Image(systemName: source.icon)
                    .font(.system(size: 30))
                    .foregroundStyle(source.remaining > 0 ? Color.accentColor : Color.secondary)
                    .symbolEffect(.bounce, value: source.remaining)
            }
            Text(source.name).font(.headline)
            Text(source.remaining > 0 ? "\(source.remaining) da sistemare" : "in ordine ✓")
                .font(.caption).foregroundStyle(source.remaining > 0 ? Color.secondary : Color.green)
                .contentTransition(.numericText())
        }
        .frame(width: 200)
    }
}

private struct DestTile: View {
    let dest: MoveShow.Dest
    let size: CGSize
    let color: Color
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: dest.isTrash ? "trash.fill" : "folder.fill")
                .font(.system(size: min(42, size.height * 0.36)))
                .foregroundStyle(color.gradient)
                .shadow(color: color.opacity(0.4), radius: dest.count > 0 ? 6 : 0)
                .keyframeAnimator(initialValue: 1.0, trigger: dest.bump) { v, s in
                    v.scaleEffect(s)
                } keyframes: { _ in
                    CubicKeyframe(1.22, duration: 0.12)
                    SpringKeyframe(1.0, duration: 0.3)
                }
            Text(dest.name).font(.callout.bold()).lineLimit(1).truncationMode(.tail)
            Text(dest.lastMini.isEmpty ? (dest.isTrash ? "file simili" : " ") : "› " + dest.lastMini)
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text("\(dest.count) / \(dest.total)")
                .font(.caption.monospacedDigit().bold())
                .foregroundStyle(dest.count == dest.total && dest.total > 0 ? Color.green : Color.secondary)
                .contentTransition(.numericText())
        }
        .padding(8)
        .frame(width: size.width, height: size.height)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(color.opacity(dest.count > 0 ? 0.14 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(color.opacity(dest.count > 0 ? 0.6 : 0.25), lineWidth: 1)
        )
    }
}

private struct FlyingFile: View {
    let flight: MoveShow.Flight
    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: flight.url.path))
                .resizable()
                .frame(width: 40, height: 40)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            Text(flight.name)
                .font(.caption2)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 120)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(.regularMaterial))
        }
        .scaleEffect(flight.landed ? 0.45 : 1.0)
        .rotationEffect(.degrees(flight.landed ? Double(flight.id % 2 == 0 ? 12 : -12) : 0))
        .opacity(flight.landed ? 0.2 : 1)
    }
}
