import SwiftUI
import AppKit

/// I colori della Panoramica, chiari e scuri. Il giallo è solo per la cosa da fare adesso.
struct ShelfColors {
    let dark: Bool
    private static func c(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    var page: Color { Self.c(dark ? 0x0D1B2C : 0xEEF7FA) }
    var ink: Color { Self.c(dark ? 0xEAF4FA : 0x12365C) }
    var soft: Color { Self.c(dark ? 0xA9C1D6 : 0x4A6480) }
    var line: Color { Self.c(dark ? 0x2A435E : 0xC6DBE5) }
    var plank: Color { Self.c(dark ? 0x4E7090 : 0x12365C) }
    var freeSpace: Color { Self.c(dark ? 0x15293F : 0xFFFFFF) }
    var button: Color { Self.c(dark ? 0x1B334D : 0xFFFFFF) }
    var card: Color { Self.c(dark ? 0x1A416C : 0x12365C) }
    var cardSoft: Color { Self.c(0xD6E6F1) }
    var trend: Color { Self.c(dark ? 0x6DB5F2 : 0x1F6FD6) }
    let yellow = ShelfColors.c(0xFFCF33)
    let onYellow = ShelfColors.c(0x2E2300)
    func book(_ i: Int) -> Color {
        let light: [UInt32] = [0x1C4E86, 0x2467AE, 0x2F8AC0, 0x35A3BE, 0x54B9BD, 0x8CCFCB, 0xA9D9D3]
        let night: [UInt32] = [0x2B629E, 0x347DC4, 0x3E9BD0, 0x43AFC8, 0x5FC0C2, 0x86CBC7, 0xA0D3CD]
        let a = dark ? night : light
        return Self.c(a[min(i, a.count - 1)])
    }
}

/// La schermata principale: «Lo scaffale» (2.0). Il disco è uno scaffale, ogni libro è spazio occupato
/// e quello giallo è da togliere. I calcoli stanno in Dashboard.swift.
struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @StateObject private var dash: DashModel
    @State private var showMore = false
    @AppStorage("panoramica.dettagli") private var showDetails = false
    private let open: (SidebarItem) -> Void

    init(demo: DashInput? = nil, open: @escaping (SidebarItem) -> Void = { _ in }) {
        _dash = StateObject(wrappedValue: DashModel(demo: demo))
        self.open = open
    }

    private var c: ShelfColors { ShelfColors(dark: scheme == .dark) }
    private var s: DashState { dash.state }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 860
            let side: CGFloat = compact ? 24 : 36
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(dateLine).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(c.soft)
                    hero(width: geo.size.width - side * 2)
                    ShelfView(state: s, colors: c, height: min(max(geo.size.height * 0.31, 130), 300), onApps: { open(.apps) },
                              onHighlight: { if let h = s.highlight { go(h.kind) } })
                        .padding(.top, 4)
                    actions(compact: compact).padding(.top, 16)
                    quick(compact: compact).padding(.top, 20)
                    details.padding(.top, 22)
                }
                .padding(.horizontal, side)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
        }
        .background(c.page)
        .foregroundStyle(c.ink)
        .onAppear { sync(model.report); dash.refresh(model) }
        // Si usa il valore nuovo: questi avvisi arrivano un attimo prima che il modello cambi.
        .onReceive(model.$report) { sync($0) }
        .onChange(of: model.disk.available) { _, _ in sync(model.report) }
        .onChange(of: model.spaceHistory) { _, _ in sync(model.report) }
        .onChange(of: model.backupChecked) { _, _ in sync(model.report) }
        .onChange(of: model.isScanning) { _, scanning in if !scanning { dash.refresh(model, force: true) } }
        .onChange(of: model.loadingSaved) { _, loading in if !loading { dash.refresh(model, force: true) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in dash.refresh(model) }
    }

    private func sync(_ report: ScanReport?) { dash.update(from: model, report: report) }

    private var dateLine: String {
        let it = Locale(identifier: "it_IT")
        let day = s.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(it))
        guard let d = s.scanDate else { return day }
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: s.now)).day ?? 0
        return "\(day) · analisi di \(Dash.ago(n)), \(d.formatted(.dateTime.hour().minute().locale(it)))"
    }

    // MARK: Il numero

    /// Tre misure: finestra grande, normale (numero e grafico più piccoli) e piccola (senza grafico, resta il confronto).
    private func hero(width: CGFloat) -> some View {
        let n = Dash.split(s.free)
        let compact = width < 780, wide = width >= 1000
        return HStack(alignment: .center, spacing: compact ? 18 : (wide ? 26 : 20)) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(n.0).font(.system(size: compact ? 72 : (wide ? 100 : 78), weight: .black, design: .rounded)).tracking(-2).monospacedDigit()
                    .rolling(s.free)
                Text("\(n.1) liberi").font(.system(size: compact ? 22 : (wide ? 28 : 23), weight: .heavy, design: .rounded))
            }
            .lineLimit(1).fixedSize()
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 3) {
                deltaText
                if s.margin >= 0 {
                    Text("\(Dash.size(s.margin)) sopra il minimo consigliato, il 20% del disco")
                } else {
                    Label("\(Dash.size(s.margin)) sotto il minimo consigliato: il Mac può rallentare", systemImage: "exclamationmark.triangle.fill")
                        .fontWeight(.bold).foregroundStyle(c.ink)
                }
            }
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .foregroundStyle(c.soft)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 210, maxWidth: 290, alignment: .leading)
            Spacer(minLength: 0)
            if !compact && s.trend.count > 1 { TrendLine(state: s, colors: c, narrow: !wide).frame(width: wide ? 220 : 160) }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var deltaText: some View {
        if let d = s.delta, let cmp = s.comparison {
            if abs(d) < 100_000_000 {
                Text("Stabile \(cmp.label)")
            } else {
                (Text(Dash.signed(d)).font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundColor(c.ink) + Text(" \(cmp.label)"))
            }
        } else {
            Text("Da oggi tengo il conto: da domani vedi se sale o scende.")
        }
    }

    // MARK: Cosa fare

    @ViewBuilder
    private func actions(compact: Bool) -> some View {
        let others = Array(s.tips.dropFirst())
        let shown = showMore ? others : Array(others.prefix(2))
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { t in
                row(t)
                Rectangle().fill(c.line).frame(height: 1)
            }
            if others.count > 2 {
                Button(showMore ? "Mostra meno" : (others.count == 3 ? "Un altro suggerimento" : "Altri \(others.count - 2) suggerimenti")) { Motion.run { showMore.toggle() } }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .bold, design: .rounded)).padding(.top, 10)
            }
            if let f = s.fineText {
                Button { open(.health) } label: { Label(f, systemImage: "checkmark") }
                    .buttonStyle(.plain).foregroundStyle(c.soft).padding(.top, 10)
                    .help("Apri Salute del Mac")
            }
            if s.hiddenCount > 0 {
                Button(s.hiddenCount == 1 ? "Un suggerimento nascosto: mostralo" : "\(s.hiddenCount) suggerimenti nascosti: mostrali") { dash.showAll() }
                    .buttonStyle(.plain).foregroundStyle(c.soft).padding(.top, 8)
            }
        }
        .font(.system(size: 13, weight: .medium, design: .rounded))
        .frame(maxWidth: .infinity, alignment: .topLeading)

        if compact {
            VStack(alignment: .leading, spacing: 12) { mainCard; list }
        } else {
            HStack(alignment: .top, spacing: 26) { mainCard.frame(maxWidth: .infinity); list }
        }
    }

    @ViewBuilder
    private var mainCard: some View {
        if model.isScanning && s.scanDate == nil {
            card(eyebrow: "Analisi in corso", icon: "magnifyingglass", title: "Sto guardando che cosa occupa il disco",
                 why: "Legge soltanto, non tocca nessun file. Può durare qualche minuto.") {
                Button("Interrompi") { model.cancelScan() }.buttonStyle(CardLink(colors: c))
            }
        } else if model.loadingSaved && s.scanDate == nil {
            card(eyebrow: "Un momento", icon: "clock", title: "Riapro l'ultima analisi", why: "Controllo che i file ci siano ancora.") { ProgressView().controlSize(.small) }
        } else if s.scanDate == nil {
            card(eyebrow: "Comincia da qui", icon: "sparkle", title: "Fai la prima analisi",
                 why: (model.wasCancelled ? "L'ultima è stata interrotta. " : "")
                    + "Scopri che cosa occupa il disco e che cosa puoi togliere. Legge soltanto, non tocca nessun file.") {
                Button { model.startScan() } label: { Label("Avvia analisi", systemImage: "magnifyingglass") }
                    .buttonStyle(YellowButton(colors: c))
            }
        } else if let t = s.tips.first {
            card(eyebrow: "Ti conviene fare questo", icon: "sparkle", title: t.title, why: t.why, bytes: t.bytes) {
                Button { go(t.kind) } label: {
                    HStack(spacing: 7) { Text(t.button); Image(systemName: "arrow.right") }
                }
                .buttonStyle(YellowButton(colors: c))
                .disabled(t.kind == .scan && model.isScanning)
                Button("Rimanda") { Motion.run { dash.postpone(t.kind) } }.buttonStyle(CardLink(colors: c))
                    .help("Lo rivedi fra \(DashHidden.postponeDays) giorni")
                Button("Ignora") { Motion.run { dash.ignore(t.kind) } }.buttonStyle(CardLink(colors: c))
                    .help("Non lo propongo più, finché non scegli di mostrarlo di nuovo")
            }
        } else {
            card(eyebrow: "Tutto in ordine", icon: "checkmark", title: "Per oggi non c'è niente da fare",
                 why: s.hiddenCount > 0 ? "Restano solo i suggerimenti che hai rimandato o ignorato." : "Quando ci sarà qualcosa da togliere o da sistemare lo trovi qui.") { EmptyView() }
        }
    }

    private func card<B: View>(eyebrow: String, icon: String, title: String, why: String, bytes: Int64 = 0,
                               @ViewBuilder buttons: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(icon == "sparkle" ? c.yellow : c.cardSoft)
                Text(eyebrow)
                Spacer(minLength: 8)
                if bytes > 0 {
                    Text(Dash.size(bytes)).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                }
            }
            .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(c.cardSoft)
            Text(title).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            Text(why).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundStyle(c.cardSoft)
            // La frase accanto ai pulsanti se c'è posto, altrimenti sotto.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { buttons(); Spacer(minLength: 16); promise }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 6) { buttons() }; promise }
            }
            .padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22).padding(.vertical, 16)
        // Larghezza minima: vedi InfoBox, evita che la finestra cresca in altezza.
        .frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(c.card))
    }

    private var promise: some View {
        Label("Nulla si sposta senza la tua conferma", systemImage: "checkmark.shield")
            .font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(c.cardSoft).fixedSize()
    }

    private func row(_ t: DashTip) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(t.kind)).font(.system(size: 17, weight: .medium)).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.system(size: 15, weight: .heavy, design: .rounded))
                Text(t.why).foregroundStyle(c.soft).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(t.button) { go(t.kind) }.buttonStyle(ShelfButton(colors: c))
                .disabled(t.kind == .scan && model.isScanning)
            Button { Motion.run { dash.postpone(t.kind) } } label: { Image(systemName: "clock").frame(width: 22, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(c.soft)
                .help("Rimanda di \(DashHidden.postponeDays) giorni").accessibilityLabel("Rimanda: \(t.title)")
            Button { Motion.run { dash.ignore(t.kind) } } label: { Image(systemName: "xmark").frame(width: 22, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(c.soft)
                .help("Ignora: non proporlo più").accessibilityLabel("Ignora: \(t.title)")
        }
        .padding(.vertical, 9)
    }

    private func icon(_ k: DashKind) -> String {
        switch k {
        case .large: return SidebarItem.large.icon
        case .duplicates: return SidebarItem.duplicates.icon
        case .caches: return SidebarItem.caches.icon
        case .apps: return SidebarItem.apps.icon
        case .installers: return "shippingbox"
        case .trash: return "trash"
        case .loose: return SidebarItem.organize.icon
        case .backup: return "externaldrive.badge.timemachine"
        case .scan: return "magnifyingglass"
        case .updates: return "arrow.down.circle"
        case .restart: return "power"
        case .battery: return "battery.25"
        }
    }

    private func go(_ k: DashKind) {
        switch k {
        case .large:
            // I numeri sono di tutto il Mac: si chiude l'eventuale ricerca in una cartella trascinata.
            model.folderScan = nil
            model.openOnlyOldLarge = true
            open(.large)
        case .duplicates:
            model.folderScan = nil
            open(.duplicates)
        case .caches, .installers: open(.caches)
        case .apps: open(.apps)
        case .loose: open(.organize)
        case .restart, .battery: open(.health)
        case .scan: model.startScan()
        case .trash: NSWorkspace.shared.open(Safety.home.appendingPathComponent(".Trash"))
        case .backup: NSWorkspace.shared.open(TimeMachine.settingsURL)
        case .updates: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
        }
    }

    // MARK: Pulsanti rapidi e dettagli

    private func quick(compact: Bool) -> some View {
        HStack(spacing: 8) {
            if !compact { Text("Vai subito a").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(c.soft) }
            ForEach([SidebarItem.organize, .rename, .compress, .convert, .photos]) { item in
                Button { open(item) } label: { Label(item.rawValue, systemImage: item.icon) }
                    .buttonStyle(ShelfButton(colors: c))
                    .modifier(SidebarDropTarget(item: item) { urls in open(item); model.handleDrop(urls, for: item) })
            }
        }
        .fixedSize()
    }

    /// Tutto quello che c'era nella Panoramica di prima.
    @ViewBuilder
    private var details: some View {
        if model.report != nil {
            VStack(alignment: .leading, spacing: 18) {
                Button { Motion.run { showDetails.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(showDetails ? 90 : 0)).frame(width: 14)
                        Text("Tutti i dettagli dell'analisi")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                if showDetails { OverviewDetails(open: open).foregroundStyle(Color.primary) }
            }
        }
    }
}

// MARK: - Lo scaffale

struct ShelfView: View {
    let state: DashState
    let colors: ShelfColors
    let height: CGFloat
    let onApps: () -> Void
    let onHighlight: () -> Void
    @State private var pulled = false

    private static let labelHeight: CGFloat = 38

    private struct Slot: Identifiable {
        var id: String { part.name }
        let part: ShelfPart
        let index: Int
        let x: CGFloat
        let width: CGFloat
        var label = false
    }

    private func slots(_ width: CGFloat) -> (books: [Slot], yellow: CGFloat, end: CGFloat) {
        let total = Double(max(state.disk.total, 1))
        let k = width / total
        var x: CGFloat = 0
        var out: [Slot] = []
        for (i, p) in state.parts.enumerated() {
            let w = CGFloat(Double(p.bytes)) * k
            out.append(Slot(part: p, index: i, x: x, width: w))
            x += w
        }
        // Le scritte solo dove ci stanno: le altre si leggono passando col mouse.
        var free: CGFloat = 0
        for i in out.indices {
            let need = max(CGFloat(out[i].part.name.count) * 7.4, 58) + 10
            let next = i + 1 < out.count ? out[i + 1].x : width
            if out[i].x >= free && (next - out[i].x >= need || i == out.count - 1) && out[i].x + need <= width {
                out[i].label = true
                free = out[i].x + need
            }
        }
        let y = state.highlight == nil ? 0 : max(8, CGFloat(Double(min(state.highlight!.bytes, state.disk.used))) * k)
        return (out, y, min(width, x + y))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let s = slots(w)
            let lift: CGFloat = 26
            let h = height - lift
            ZStack(alignment: .topLeading) {
                // Il ripiano libero
                RoundedRectangle(cornerRadius: 8).fill(colors.freeSpace)
                    .frame(width: max(0, w - s.end - 3), height: h)
                    .overlay(alignment: .topLeading) { freeText(w - s.end) }
                    .overlay(alignment: .bottomTrailing) {
                        if w - s.end > 270 && h > 160 { Laptop(colors: colors).frame(width: 110, height: 78).padding(.trailing, 26) }
                    }
                    .offset(x: s.end + 3, y: lift)

                ForEach(s.books) { slot in
                    Button { click(slot.part) } label: {
                        Books(count: max(1, min(12, Int((slot.width / 27).rounded()))), color: colors.book(slot.index), seed: slot.index)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(1, slot.width), height: h)
                    .help(help(slot.part))
                    .accessibilityLabel("\(slot.part.name), \(Dash.size(slot.part.bytes))")
                    .offset(x: slot.x, y: lift)
                }

                if let tip = state.highlight {
                    Button(action: onHighlight) { yellowBook(tip, width: s.yellow, height: h) }
                        .buttonStyle(.plain)
                        .help("\(tip.title): \(Dash.size(tip.bytes))")
                        .accessibilityLabel("\(tip.title), \(Dash.size(tip.bytes))")
                        .offset(x: s.end - s.yellow, y: pulled ? 0 : lift)
                }

                // La mensola
                RoundedRectangle(cornerRadius: 4).fill(colors.plank)
                    .frame(width: w + 20, height: 12)
                    .offset(x: -10, y: height)

                ForEach(s.books.filter(\.label)) { slot in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(slot.part.name).fontWeight(.bold)
                        Text(Dash.size(slot.part.bytes)).foregroundStyle(colors.soft)
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .lineLimit(1).fixedSize()
                    .offset(x: slot.x + 2, y: height + 18)
                }
            }
        }
        .frame(height: height + 14 + Self.labelHeight)
        .onAppear {
            // Il libro giallo sporge: movimento breve, spento con «Riduci movimento».
            if Motion.reduced { pulled = true } else { withAnimation(Motion.settle.delay(0.15)) { pulled = true } }
        }
    }

    private func yellowBook(_ tip: DashTip, width: CGFloat, height h: CGFloat) -> some View {
        // Tanto spazio da togliere = più volumi, non un libro enorme. La scritta sta su quello in mezzo.
        let count = max(1, min(8, Int((width / 34).rounded())))
        let one = width / CGFloat(count)
        return HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3).fill(colors.yellow)
                    .overlay(alignment: .top) { Rectangle().fill(colors.onYellow.opacity(0.35)).frame(height: 3).padding(.top, 16) }
                    .overlay {
                        if one >= 20 && i == count / 2 {
                            Text(tip.spine).font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(colors.onYellow)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(width: h - 40)
                                .rotationEffect(.degrees(-90))
                                .fixedSize()
                                .frame(width: one, height: h)
                                .offset(y: 8)
                        }
                    }
                    .padding(.horizontal, 1)
                    .frame(width: one, height: h)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func freeText(_ width: CGFloat) -> some View {
        if width > 150 {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ripiano libero").font(.system(size: 18, weight: .heavy, design: .rounded))
                Text(freeNote).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(colors.soft)
                    .lineLimit(3)
            }
            .frame(width: min(width - 36, 240), alignment: .leading)
            .padding(.leading, 18).padding(.top, 14)
        }
    }

    private var freeNote: String {
        guard let h = state.highlight else { return "Più è largo, più il Mac respira." }
        let after = Dash.size(state.free + h.bytes)
        return h.kind == .trash ? "Diventano \(after) svuotando il Cestino"
            : "Diventano \(after) se togli il libro giallo e svuoti il Cestino"
    }

    private func help(_ p: ShelfPart) -> String {
        let t = "\(p.name): \(Dash.size(p.bytes))"
        if p.isApps { return t + ". Clicca per vedere le app." }
        if p.url != nil { return t + ". Clicca per aprirla nel Finder." }
        return p.name == "Sistema e altro" ? t + ". macOS, libreria di Foto, dati delle app e cartelle piccole." : t
    }

    private func click(_ p: ShelfPart) {
        if p.isApps { onApps() } else if let u = p.url { NSWorkspace.shared.open(u) }
    }
}

/// Un gruppo di libri dello stesso colore: la larghezza totale è lo spazio, le altezze sono solo disegno.
private struct Books: View {
    let count: Int
    let color: Color
    let seed: Int

    var body: some View {
        Canvas { ctx, size in
            let drop: [CGFloat] = [0.06, 0.10, 0.07, 0.12, 0.08, 0.05, 0.11, 0.07, 0.10, 0.06, 0.09, 0.08]
            let w = size.width / CGFloat(count)
            for i in 0..<count {
                let top = size.height * drop[(i + seed * 5) % drop.count]
                let r = CGRect(x: CGFloat(i) * w + min(1, w * 0.1), y: top, width: max(0.8, w - 2), height: size.height - top)
                ctx.fill(Path(roundedRect: r, cornerRadius: min(3, w / 4)), with: .color(color))
                if w > 6 {
                    ctx.fill(Path(CGRect(x: r.minX, y: top + 18, width: r.width, height: 3)), with: .color(.white.opacity(0.45)))
                    ctx.fill(Path(CGRect(x: r.minX, y: top + 25, width: r.width, height: 1.5)), with: .color(.white.opacity(0.35)))
                }
            }
        }
    }
}

/// Il portatile del logo, appoggiato sul ripiano.
private struct Laptop: View {
    let colors: ShelfColors
    var body: some View {
        Canvas { ctx, s in
            let w = s.width, h = s.height
            ctx.fill(Path(roundedRect: CGRect(x: w * 0.1, y: 0, width: w * 0.8, height: h * 0.86), cornerRadius: 7), with: .color(colors.plank))
            ctx.fill(Path(roundedRect: CGRect(x: w * 0.15, y: h * 0.07, width: w * 0.7, height: h * 0.72), cornerRadius: 3), with: .color(colors.book(2)))
            var base = Path()
            base.addLines([CGPoint(x: 0, y: h * 0.89), CGPoint(x: w, y: h * 0.89), CGPoint(x: w * 0.93, y: h), CGPoint(x: w * 0.07, y: h)])
            base.closeSubpath()
            ctx.fill(base, with: .color(colors.plank))
            let m = CGPoint(x: w / 2, y: h * 0.43), a = h * 0.29, b = a * 0.22
            var star = Path()
            let tips: [(CGFloat, CGFloat)] = [(0, -a), (b, -b), (a, 0), (b, b), (0, a), (-b, b), (-a, 0), (-b, -b)]
            star.addLines(tips.map { CGPoint(x: m.x + $0.0, y: m.y + $0.1) })
            star.closeSubpath()
            ctx.fill(star, with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}

/// Lo spazio libero degli ultimi 30 giorni, con il minimo consigliato.
struct TrendLine: View {
    let state: DashState
    let colors: ShelfColors
    /// Poco posto: le due scritte una sotto l'altra.
    var narrow = false

    var body: some View {
        let points = state.trend
        let values = points.map { Double($0.free) } + [Double(state.minimum)]
        let lo = values.min() ?? 0, hi = max(values.max() ?? 1, lo + 1)
        VStack(alignment: .leading, spacing: 3) {
            Canvas { ctx, size in
                guard let a = points.first?.date, let b = points.last?.date, b > a else { return }
                func at(_ d: Date, _ v: Double) -> CGPoint {
                    CGPoint(x: 5 + (size.width - 10) * d.timeIntervalSince(a) / b.timeIntervalSince(a),
                            y: 5 + (size.height - 10) * (1 - (v - lo) / (hi - lo)))
                }
                var base = Path()
                let y = at(a, Double(state.minimum)).y
                base.move(to: CGPoint(x: 0, y: y)); base.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(base, with: .color(colors.soft.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                var line = Path()
                line.addLines(points.map { at($0.date, Double($0.free)) })
                ctx.stroke(line, with: .color(colors.trend), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                let end = at(b, Double(points.last!.free))
                ctx.fill(Path(ellipseIn: CGRect(x: end.x - 4.5, y: end.y - 4.5, width: 9, height: 9)), with: .color(colors.trend))
            }
            .frame(height: narrow ? 44 : 56)
            let captions = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout())
            captions {
                Text("\(Dash.ago(days)): \(Dash.size(points.first?.free ?? 0))")
                if !narrow { Spacer(minLength: 4) }
                Text("minimo \(Dash.size(state.minimum))")
            }
            .font(.system(size: 11.5, weight: .medium, design: .rounded)).foregroundStyle(colors.soft).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spazio libero: \(Dash.ago(days)) \(Dash.size(points.first?.free ?? 0)), oggi \(Dash.size(state.free))")
    }

    private var days: Int {
        let cal = Calendar.current
        guard let a = state.trend.first?.date else { return 0 }
        return cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: state.now)).day ?? 0
    }
}

// MARK: - Pulsanti

private struct YellowButton: ButtonStyle {
    let colors: ShelfColors
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .heavy, design: .rounded)).foregroundStyle(colors.onYellow)
            .padding(.horizontal, 16).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(colors.yellow))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .modifier(Press(on: configuration.isPressed))
            .contentShape(Rectangle())
    }
}

private struct CardLink: ButtonStyle {
    let colors: ShelfColors
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(colors.cardSoft)
            .padding(.horizontal, 10).frame(height: 38)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

private struct ShelfButton: ButtonStyle {
    let colors: ShelfColors
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(colors.ink)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(colors.button))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(colors.line))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .modifier(Press(on: configuration.isPressed))
            .contentShape(Rectangle())
    }
}

// MARK: - Dettagli

/// I riquadri per tipo, le cartelle della cartella Inizio e i numeri dell'analisi.
struct OverviewDetails: View {
    @EnvironmentObject var model: AppModel
    let open: (SidebarItem) -> Void

    private func card(_ item: SidebarItem, _ title: String, _ icon: String, _ bytes: Int64, _ subtitle: String) -> some View {
        Button { open(item) } label: { SummaryCard(title: title, icon: icon, value: Fmt.bytes(bytes), subtitle: subtitle) }
            .buttonStyle(.plain)
            .help("Apri «\(item.rawValue)»")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let r = model.report {
                Text("Cosa si potrebbe recuperare").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    card(.duplicates, "Doppioni", "doc.on.doc", r.duplicatesReclaimable,
                         "\(r.duplicates.count) gruppi di file identici (stesso contenuto)")
                    card(.large, "File grandi e vecchi", "archivebox", r.oldLargeTotal,
                         "\(Fmt.number(r.oldLargeFiles.count)) file oltre 100 MB non usati da più di un anno")
                    card(.caches, "Cache e registri", "tray.full", r.cachesTotal,
                         "Dati temporanei che le app ricreano da sole")
                    card(.caches, "File di installazione", "shippingbox", r.installersTotal,
                         "\(Fmt.number(r.installers.count)) file .dmg / .pkg già usati di solito")
                    card(.caches, "Residui di app", "puzzlepiece.extension", r.leftoversTotal,
                         "\(r.leftovers.count) cartelle di app che sembrano disinstallate")
                    card(.apps, "App poco usate", "square.grid.2x2", r.unusedAppsTotal,
                         "\(r.unusedApps.count) app non aperte da più di 6 mesi")
                    if let trash = r.trashSize {
                        card(.caches, "Cestino", "trash", trash,
                         "Spazio occupato da file già nel Cestino")
                    }
                }

                Text("Cosa occupa spazio nella tua cartella Inizio").font(.title3.bold())
                let maxSize = max(r.homeFolders.map(\.size).max() ?? 1, 1)
                VStack(spacing: 8) {
                    ForEach(r.homeFolders) { folder in
                        HStack(spacing: 10) {
                            FileIcon(url: folder.url)
                            Text(folder.name).frame(width: 220, alignment: .leading).lineLimit(1)
                            ProgressView(value: Double(folder.size), total: Double(maxSize))
                            Text(Fmt.bytes(folder.size)).monospacedDigit().frame(width: 90, alignment: .trailing)
                            RevealButton(url: folder.url)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Analisi del \(r.date.formatted(date: .long, time: .shortened)) · durata \(Int(r.duration)) secondi")
                    Text("\(r.filesExamined) file esaminati · \(r.cloudOnlySkipped) elementi solo in iCloud saltati (non scaricati) · \(r.protectedSkipped) elementi protetti saltati · \(r.unreadable) non leggibili")
                }
                .font(.caption).foregroundStyle(.secondary)

                if !model.fullDiskAccess {
                    InfoBox(icon: "exclamationmark.triangle",
                            text: "Senza «Accesso completo al disco» alcune parti (Cestino, backup di iPhone, alcune cache) non sono misurabili. Vedi la sezione Sicurezza e permessi.",
                            tint: .orange)
                }
            }
        }
    }
}
