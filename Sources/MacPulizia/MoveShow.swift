import SwiftUI
import AppKit
import UniformTypeIdentifiers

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
    struct Flight: Identifiable { let id: Int; let url: URL; let name: String; let source: Int; let dest: Int; let icon: NSImage; var start = Date() }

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

    init(mode: Mode, toMove: [OrgFile], toTrash: [OrgFile], unified: Bool, sourceName: String, byClaude: Bool) {
        self.mode = mode
        self.byClaude = byClaude
        let srcNames: [String] = unified ? ["Download", "Scrivania", "Documenti"] : [sourceName]
        let srcIcons: [String: String] = ["Download": "arrow.down.circle.fill", "Scrivania": "menubar.dock.rectangle", "Documenti": "doc.fill"]
        func sourceIndex(_ f: OrgFile) -> Int {
            guard unified else { return 0 }
            let first = f.rel.split(separator: "/").first.map(String.init) ?? ""
            return srcNames.firstIndex(of: first) ?? 2
        }
        // Argomenti in ordine di nome (come nell'anteprima), «Da smistare» in fondo, Cestino per ultimo.
        var macros = Set(toMove.map { $0.macro }).sorted(by: OrganizerModel.topicOrder)
        // Troppe cartelle non stanno sullo schermo (diventano minuscole e l'animazione non si vede):
        // si mostrano le più piene, le altre finiscono in un'unica casella «Altre cartelle».
        var destOf: [String: Int] = [:]
        if macros.count > Self.maxTiles {
            var counts: [String: Int] = [:]
            for f in toMove { counts[f.macro, default: 0] += 1 }
            let keep = Set(macros.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }.prefix(Self.maxTiles - 1))
            macros = macros.filter { keep.contains($0) }
            macros.append(Self.otherName)
        }
        for (i, m) in macros.enumerated() { destOf[m] = i }
        func destIndex(_ f: OrgFile) -> Int { destOf[f.macro] ?? destOf[Self.otherName] ?? 0 }
        var dests = macros.enumerated().map { i, m in
            Dest(id: i, name: m, isTrash: false, total: toMove.filter { destIndex($0) == i }.count)
        }
        if !toTrash.isEmpty { dests.append(Dest(id: dests.count, name: "Cestino", isTrash: true, total: toTrash.count)) }
        let trashIndex = dests.count - 1
        // Stesso ordine dello spostamento vero: prima i simili nel Cestino, poi gli altri.
        var items = toTrash.map { Item(url: $0.url, name: $0.name, source: sourceIndex($0), dest: trashIndex, mini: "") }
        items += toMove.map { f in
            Item(url: f.url, name: f.targetName, source: sourceIndex(f), dest: destIndex(f),
                 mini: destIndex(f) == destOf[Self.otherName] ? f.macro : f.mini)
        }
        self.items = items
        self.dests = dests
        self.sources = srcNames.enumerated().map { i, n in
            Source(id: i, name: n, icon: srcIcons[n] ?? "folder.fill", remaining: items.filter { $0.source == i }.count)
        }
        self.pace = ShowPace(count: items.count)
    }

    var total: Int { items.count }

    static let maxTiles = 16
    static let otherName = "Altre cartelle"
    /// Ogni quanto si aggiorna la scena: con migliaia di file, aggiornarla a ogni file bloccava l'animazione.
    static let tick = 0.1

    private var pending: [Int] = []
    private var ticker: Task<Void, Never>?

    /// Segna che l'elemento numero `index` (stesso ordine di `items`) è partito.
    /// La scena si aggiorna a scatti di 0,1 s: qualche icona vola, le altre arrivano direttamente.
    func launch(_ index: Int) {
        guard items.indices.contains(index) else { return }
        pending.append(index)
        if ticker == nil {
            ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(Self.tick * 1_000_000_000))
                    guard let self else { return }
                    self.flush()
                    if self.finished { self.ticker = nil; return }
                }
            }
        }
    }

    /// Applica in un colpo solo tutto quello che è partito dall'ultimo scatto.
    private func flush(flights allowFlights: Bool = true) {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        done = max(done, (batch.max() ?? 0) + 1)
        current = items[batch.last!].name
        var leaving: [Int: Int] = [:]
        for i in batch { leaving[items[i].source, default: 0] += 1 }
        for (src, n) in leaving where sources.indices.contains(src) {
            sources[src].remaining = max(0, sources[src].remaining - n)
        }
        // Al massimo 3 icone in volo per scatto (circa 30 al secondo), sparse nel gruppo.
        // Con «Riduci movimento» niente voli: salgono solo i numeri.
        let room = allowFlights && !Motion.reduced ? max(0, (fast ? 8 : 30) - flights.count) : 0
        let flyCount = min(batch.count, fast ? 1 : 3, room)
        var flying = Set<Int>()
        if flyCount > 0 {
            let step = Double(batch.count) / Double(flyCount)
            for k in 0..<flyCount { flying.insert(batch[min(batch.count - 1, Int(Double(k) * step))]) }
        }
        var direct: [Int: (Int, String)] = [:]
        for i in batch where !flying.contains(i) {
            let it = items[i]
            direct[it.dest, default: (0, "")].0 += 1
            if !it.mini.isEmpty { direct[it.dest]?.1 = it.mini }
        }
        for (d, v) in direct { land(dest: d, mini: v.1, count: v.0) }
        for (k, i) in flying.sorted().enumerated() {
            let it = items[i]
            let f = Flight(id: i, url: it.url, name: it.name, source: it.source, dest: it.dest, icon: Self.icon(for: it.url))
            // Partenze sfalsate dentro lo scatto, così le icone non partono tutte insieme.
            let start = 0.02 + Double(k) * Self.tick / Double(max(flyCount, 1))
            DispatchQueue.main.asyncAfter(deadline: .now() + start) { [weak self] in
                guard let self else { return }
                // Il volo è disegnato fotogramma per fotogramma dall'ora di partenza (vedi FlyingFile):
                // prima era un'animazione SwiftUI avviata 0,03 s dopo, e con migliaia di file il Mac,
                // occupato, mostrava partenza e arrivo nello stesso fotogramma: l'icona compariva già arrivata.
                var f = f
                f.start = Date()
                self.flights.append(f)
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightTime + 0.03) { [weak self] in
                    guard let self else { return }
                    self.flights.removeAll { $0.id == i }
                    self.land(dest: it.dest, mini: it.mini, count: 1)
                }
            }
        }
    }

    private func land(dest: Int, mini: String, count: Int) {
        guard dests.indices.contains(dest) else { return }
        Motion.run(Motion.settle) {
            dests[dest].count = min(dests[dest].total, dests[dest].count + count)
            if !Motion.reduced { dests[dest].bump += 1 }
            if !mini.isEmpty { dests[dest].lastMini = mini }
        }
    }

    /// Icone per tipo di file, lette una volta sola (leggerle per ogni file a ogni fotogramma rallentava tutto).
    private static var iconCache: [String: NSImage] = [:]
    static func icon(for url: URL) -> NSImage {
        let ext = url.pathExtension.lowercased()
        if let i = iconCache[ext] { return i }
        let type = UTType(filenameExtension: ext) ?? .data
        let i = NSWorkspace.shared.icon(for: type)
        iconCache[ext] = i
        return i
    }

    /// Anteprima: simula tutto senza toccare nessun file.
    func runPreview() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            // In veloce i file partono a gruppi: una pausa per ogni file, anche brevissima, con migliaia di file
            // durava oltre un minuto (ogni pausa costa più del previsto mentre la scena si ridisegna).
            let chunk = max(1, self.items.count / 150)
            var i = 0
            while i < self.items.count {
                if Task.isCancelled { return }
                let n = self.fast ? chunk : 1
                for j in i..<min(self.items.count, i + n) { self.launch(j) }
                i += n
                let d = self.fast ? 0.01 : self.pace.delay
                try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
            }
            try? await Task.sleep(nanoseconds: UInt64((Self.flightTime + 0.15) * 1_000_000_000))
            self.finish(summary: nil)
        }
    }

    func stop() { task?.cancel(); ticker?.cancel(); ticker = nil }

    func finish(summary: String?) {
        flush(flights: false)
        self.summary = summary
        Motion.run { finished = true }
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
                    .symbolEffect(.pulse, isActive: !show.finished && !Motion.reduced)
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
                    .motion(Motion.quick, value: show.done)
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

    /// Disposizione: tutti i file partono dalla cartella al centro e volano verso le cartelle
    /// per argomento, sparse in cerchio tutto intorno.
    private struct Layout {
        var center: CGPoint = .zero
        var dests: [CGPoint] = []
        var tile = CGSize(width: 130, height: 92)
    }

    private func layout(_ size: CGSize) -> Layout {
        var l = Layout()
        l.center = CGPoint(x: size.width / 2, y: size.height / 2)
        let n = max(show.dests.count, 1)
        // Spazio per ogni cartella lungo l'ellisse, da cui la grandezza delle caselle.
        let rx0 = size.width / 2 - 20, ry0 = size.height / 2 - 20
        let perimeter = 2 * Double.pi * ((Double(rx0 * rx0 + ry0 * ry0)) / 2).squareRoot()
        let room = CGFloat(perimeter / Double(n))
        let w = max(86, min(150, room * 0.92))
        l.tile = CGSize(width: w, height: max(64, min(104, w * 0.72)))
        let rx = max(160, size.width / 2 - l.tile.width / 2 - 14)
        let ry = max(120, size.height / 2 - l.tile.height / 2 - 10)
        for i in 0..<show.dests.count {
            // Si parte dall'alto e si gira in senso orario.
            let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
            l.dests.append(CGPoint(x: l.center.x + rx * CGFloat(cos(a)), y: l.center.y + ry * CGFloat(sin(a))))
        }
        return l
    }

    @ViewBuilder
    private func stage(size: CGSize) -> some View {
        let l = layout(size)
        ZStack {
            // Raggi leggeri dal centro verso ogni cartella: si capisce subito dove va ogni file.
            Path { p in
                for d in l.dests { p.move(to: l.center); p.addLine(to: d) }
            }
            .stroke(Color.secondary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
            ForEach(show.dests) { d in
                DestTile(dest: d, size: l.tile, color: color(d))
                    .position(l.dests[d.id])
            }
            HubCard(sources: show.sources, finished: show.finished)
                .position(l.center)
                .zIndex(5)
            ForEach(show.flights) { f in
                FlyingFile(flight: f, from: l.center, to: l.dests[min(f.dest, l.dests.count - 1)])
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

/// La cartella al centro: qui ci sono tutti i file da sistemare.
private struct HubCard: View {
    let sources: [MoveShow.Source]
    let finished: Bool
    private var remaining: Int { sources.reduce(0) { $0 + $1.remaining } }
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(.background)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .frame(width: 104, height: 104)
                Circle()
                    .stroke(MoveShowView.claudeOrange.opacity(remaining > 0 ? 0.7 : 0.2), lineWidth: 3)
                    .frame(width: 104, height: 104)
                Image(systemName: remaining > 0 ? "tray.full.fill" : "checkmark.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(remaining > 0 ? MoveShowView.claudeOrange : Color.green)
            }
            Text(remaining > 0 ? "\(remaining) da sistemare" : "Tutto in ordine ✓")
                .font(.headline)
                .foregroundStyle(remaining > 0 ? Color.primary : Color.green)
                .contentTransition(.numericText())
            if sources.count > 1 {
                Text(sources.filter { $0.remaining > 0 }.map { "\($0.name) \($0.remaining)" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if let s = sources.first {
                Text(s.name).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
        .frame(maxWidth: 260)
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

/// Un file in volo dal centro alla sua cartella. La posizione si calcola a ogni fotogramma dall'ora di partenza,
/// così il volo si vede sempre, anche quando il Mac è occupato a spostare migliaia di file.
private struct FlyingFile: View {
    let flight: MoveShow.Flight
    let from: CGPoint
    let to: CGPoint

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = min(1, max(0, ctx.date.timeIntervalSince(flight.start) / MoveShow.flightTime))
            let e = 1 - pow(1 - t, 3)                       // parte veloce e rallenta all'arrivo
            let lift = -50 * sin(Double.pi * t)             // piccolo arco verso l'alto
            content
                .scaleEffect(1 - 0.55 * e)
                .rotationEffect(.degrees(e * Double(flight.id % 2 == 0 ? 12 : -12)))
                .opacity(t > 0.85 ? max(0.15, 1 - (t - 0.85) / 0.15) : 1)
                .position(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e + lift)
        }
        .allowsHitTesting(false)
    }

    private var content: some View {
        VStack(spacing: 2) {
            Image(nsImage: flight.icon)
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
    }
}
