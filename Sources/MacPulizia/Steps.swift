import SwiftUI
import AppKit

// I mattoni di ogni sezione (2.6): una cosa alla volta, lo stesso disegno ovunque.
// Nasce dalla schermata «Mail» della 2.4.

/// Il segno grande in cima al passo.
enum StepMark: Equatable {
    case icon(String)
    /// Lavoro in corso; con la frazione l'anello si riempie.
    case working(String, Double?)
    case done
    case trouble
}

/// Il passo di adesso: segno, una frase grande, una riga di spiegazione e i pulsanti che servono.
struct StepHero<Actions: View>: View {
    let mark: StepMark
    let tint: Color
    let title: String
    let text: String
    let actions: Actions
    @State private var shakes = 0

    init(_ mark: StepMark, _ tint: Color, _ title: String, _ text: String = "", @ViewBuilder actions: () -> Actions) {
        self.mark = mark; self.tint = tint; self.title = title; self.text = text
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 14) {
            picture.accessibilityHidden(true)
            Text(title).font(.largeTitle.bold()).monospacedDigit().multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 380)
                .accessibilityAddTraits(.isHeader)
            if !text.isEmpty {
                Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    // Larghezza minima: senza, macOS calcola altezze enormi con il testo a capo ogni lettera.
                    .frame(minWidth: 380, maxWidth: 520)
            }
            actions
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .transition(.step)
    }

    @ViewBuilder private var picture: some View {
        switch mark {
        case .icon(let n): IconTile(icon: n, tint: tint, side: 78)
        case .working(let n, let f): WorkingMark(icon: n, tint: tint, fraction: f)
        case .done: DoneMark()
        case .trouble:
            IconTile(icon: "exclamationmark", tint: .orange, side: 78)
                .shake(on: shakes)
                .onAppear { shakes += 1 }
        }
    }
}

extension StepHero where Actions == EmptyView {
    init(_ mark: StepMark, _ tint: Color, _ title: String, _ text: String = "") {
        self.init(mark, tint, title, text) { EmptyView() }
    }
}

struct IconTile: View {
    let icon: String
    let tint: Color
    var side: CGFloat = 40
    var body: some View {
        Image(systemName: icon).font(.system(size: side * 0.44, weight: .medium)).foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: side * 0.28, style: .continuous).fill(tint.opacity(0.14)))
    }
}

/// Lavoro in corso: l'icona respira e l'anello segue l'avanzamento vero, se si conosce.
struct WorkingMark: View {
    let icon: String
    let tint: Color
    var fraction: Double?
    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.12))
            if let f = fraction {
                Circle().stroke(tint.opacity(0.2), lineWidth: 5)
                Circle().trim(from: 0, to: min(max(f, 0), 1))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .motion(Motion.step, value: f)
            }
            Image(systemName: icon).font(.system(size: 32, weight: .medium)).foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: !Motion.reduced)
        }
        .frame(width: 82, height: 82)
    }
}

/// Fatto: il cerchio si chiude e la spunta si disegna. Una volta sola.
struct DoneMark: View {
    var side: CGFloat = 82
    @State private var ring: CGFloat = 0
    @State private var tick: CGFloat = 0

    private struct Tick: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + r.width * 0.30, y: r.minY + r.height * 0.52))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.44, y: r.minY + r.height * 0.66))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.71, y: r.minY + r.height * 0.37))
            return p
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.green.opacity(0.13))
            Circle().trim(from: 0, to: ring)
                .stroke(Color.green, style: StrokeStyle(lineWidth: side * 0.06, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Tick().trim(from: 0, to: tick)
                .stroke(Color.green, style: StrokeStyle(lineWidth: side * 0.075, lineCap: .round, lineJoin: .round))
        }
        .frame(width: side, height: side)
        .scaleEffect(ring < 1 ? 0.92 : 1)
        .onAppear {
            if Motion.reduced { ring = 1; tick = 1; return }
            withAnimation(Motion.settle) { ring = 1 }
            withAnimation(.easeOut(duration: 0.26).delay(0.22)) { tick = 1 }
        }
    }
}

/// Il pulsante del passo: uno solo per schermata.
struct BigButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, _ action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).font(.title3.bold()).padding(.horizontal, 16).padding(.vertical, 5) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}

/// In cima a un elenco: la sezione, che cosa c'è e che cosa fare. Una riga ciascuno.
struct StepTitle<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let text: String
    let trailing: Trailing

    init(_ item: SidebarItem, _ title: String, _ text: String, @ViewBuilder trailing: () -> Trailing) {
        icon = item.icon; tint = item.color; self.title = title; self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            IconTile(icon: icon, tint: tint, side: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold()).monospacedDigit().rolling(title).accessibilityAddTraits(.isHeader)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 260, alignment: .leading)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 4)
    }
}

extension StepTitle where Trailing == EmptyView {
    init(_ item: SidebarItem, _ title: String, _ text: String) { self.init(item, title, text) { EmptyView() } }
}

/// A che punto sei: «1 Cartella · 2 Claude · 3 Controlla». Si può tornare indietro con un clic.
struct StepTrail: View {
    let names: [String]
    /// Da 0. Uguale a `names.count` quando è tutto fatto.
    let current: Int
    var back: ((Int) -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                if i > 0 {
                    Capsule().fill(i <= current ? Color.accentColor : Color.primary.opacity(0.15)).frame(width: 28, height: 2)
                }
                Button { back?(i) } label: {
                    HStack(spacing: 6) {
                        StepBadge(n: i + 1, done: i < current, active: i == current)
                        Text(name).font(.callout.weight(i == current ? .bold : .regular))
                            .foregroundStyle(i == current ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(back != nil && i < current)
                .help(back != nil && i < current ? "Torna a «\(name)»" : "")
                .accessibilityLabel("Passo \(i + 1) di \(names.count): \(name)")
                .accessibilityValue(i < current ? "fatto" : (i == current ? "adesso" : "dopo"))
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity)
        .motion(value: current)
        .onChange(of: current) { _, c in
            if names.indices.contains(c) { AccessibilityNotification.Announcement("Passo \(c + 1) di \(names.count): \(names[c])").post() }
        }
    }
}

/// La riga che apre e chiude un gruppo. Da sola quando sotto c'è un elenco lungo (che così resta «pigro»).
struct FoldHeader: View {
    let title: String
    var icon: String? = nil
    var tint: Color = .secondary
    var detail: String = ""
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button { Motion.run { toggle() } } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
                if let icon { Image(systemName: icon).foregroundStyle(tint).frame(width: 22) }
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "aperto" : "chiuso")
    }
}

/// Un riquadro chiuso che si apre con un clic.
struct Fold<Content: View>: View {
    let title: String
    var icon: String?
    var tint: Color
    var detail: String
    let content: Content
    @State private var open: Bool

    init(_ title: String, icon: String? = nil, tint: Color = .secondary, detail: String = "", open: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.tint = tint; self.detail = detail
        _open = State(initialValue: open)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FoldHeader(title: title, icon: icon, tint: tint, detail: detail, isOpen: open) { open.toggle() }
            if open {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4).padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        // Mentre si apre, il contenuto non esce dal riquadro.
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// La spiegazione lunga: c'è, ma si legge solo se serve.
struct HowItWorks: View {
    let text: String
    var body: some View {
        Fold("Come funziona", icon: "questionmark.circle") {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 380, alignment: .leading)
        }
    }
}

/// Lo spazio in mezzo alla pagina per un passo solo.
struct StepColumn<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(spacing: 16) { content }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 12)
    }
}

extension Fmt {
    /// «1.397», non «1397».
    /// (Il formato italiano di Apple mette il punto solo da 10.000 in su.)
    static func number(_ n: Int) -> String {
        var out = ""
        for (i, c) in String(n.magnitude).reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(".") }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + String(out.reversed())
    }
    /// «1 file», «1.397 file»; «1 cartella», «3 cartelle».
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(number(n)) \(n == 1 ? one : many)" }
}
