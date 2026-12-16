import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview = "Panoramica"
    case health = "Salute del Mac"
    case duplicates = "Doppioni"
    case large = "File grandi e vecchi"
    case caches = "Cache e residui"
    case apps = "App"
    case startup = "App all'avvio"
    case photos = "Foto"
    case organize = "Organizza"
    case compress = "Comprimi"
    case rename = "Rinomina"
    case folderIcons = "Icone cartelle"
    case history = "Cronologia e ripristino"
    case safety = "Sicurezza e permessi"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .duplicates: return "doc.on.doc"
        case .large: return "archivebox"
        case .caches: return "tray.full"
        case .apps: return "square.grid.2x2"
        case .photos: return "photo.on.rectangle"
        case .organize: return "folder.badge.gearshape"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .rename: return "character.cursor.ibeam"
        case .health: return "heart.text.square"
        case .startup: return "power.circle"
        case .folderIcons: return "paintpalette"
        case .history: return "clock.arrow.circlepath"
        case .safety: return "lock.shield"
        }
    }

    /// Colore dell'icona (come nelle Impostazioni di macOS).
    var color: Color {
        switch self {
        case .overview: return .blue
        case .health: return .pink
        case .duplicates: return .orange
        case .large: return .brown
        case .caches: return .teal
        case .apps: return .indigo
        case .startup: return .red
        case .photos: return .yellow
        case .organize: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .compress: return .green
        case .rename: return .purple
        case .folderIcons: return .mint
        case .history: return .gray
        case .safety: return Color(red: 0.2, green: 0.55, blue: 0.35)
        }
    }

    /// Le voci divise in gruppi, come in CleanMyMac.
    struct MenuSection: Identifiable { var id: String { title }; let title: String; let items: [SidebarItem] }
    static let groups: [MenuSection] = [
        MenuSection(title: "Analisi", items: [.overview, .health, .duplicates, .large, .caches, .apps, .startup, .photos]),
        MenuSection(title: "Riordino", items: [.organize, .rename, .compress, .folderIcons]),
        MenuSection(title: "Sicurezza", items: [.history, .safety]),
    ]
}

/// Barra laterale: intestazione con l'icona, voci a gruppi con icone colorate e spazio recuperabile,
/// e in fondo lo spazio libero sul disco. Qui la List va bene: è la stessa barra statica usata fino alla 1.0.2
/// senza problemi (i crash di macOS 27 riguardano le liste di dati che cambiano, non questa).
struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: SidebarItem?
    @State private var disk: (free: Int64, total: Int64)?

    var body: some View {
        // List standard di macOS: con uno ScrollView fatto a mano, su macOS 27 i clic finivano sulla voce sopra.
        List(selection: $selection) {
            header
                .listRowSeparator(.hidden)
                .selectionDisabled()
            ForEach(SidebarItem.groups) { g in
                Section(g.title) {
                    ForEach(g.items) { item in
                        SidebarLabel(item: item, badge: badge(item))
                            .tag(item)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { footer }
        .onAppear(perform: readDisk)
        .onChange(of: model.report?.date) { _, _ in readDisk() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Neatnik").font(.title3.bold())
                Text("Il tuo Mac in ordine").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let d = disk, d.total > 0 {
                let used = Double(d.total - d.free) / Double(d.total)
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive").foregroundStyle(.secondary)
                    Text("Disco").font(.caption.bold())
                    Spacer()
                    Text("\(Fmt.bytes(d.free)) liberi").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.18))
                        Capsule()
                            .fill(LinearGradient(colors: used > 0.9 ? [.orange, .red] : [.teal, .blue],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, geo.size.width * used))
                    }
                }
                .frame(height: 6)
                Text("Usati \(Int((used * 100).rounded()))% di \(Fmt.bytes(d.total))").font(.caption2).foregroundStyle(.secondary)
            }
            Text("Versione \(AppInfo.version)").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(.bar)
    }

    /// Lo spazio che si può recuperare, accanto alle voci dell'analisi.
    private func badge(_ item: SidebarItem) -> String? {
        guard let r = model.report else { return nil }
        let bytes: Int64
        switch item {
        case .duplicates: bytes = r.duplicatesReclaimable
        case .large: bytes = r.oldLargeTotal
        case .caches: bytes = r.cachesTotal + r.leftoversTotal
        case .apps: bytes = r.unusedAppsTotal
        default: return nil
        }
        return bytes > 0 ? Fmt.bytes(bytes) : nil
    }

    private func readDisk() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return }
        disk = (Int64(v.volumeAvailableCapacityForImportantUsage ?? 0), Int64(total))
    }
}

/// Una voce della barra laterale: icona colorata, nome e spazio recuperabile.
struct SidebarLabel: View {
    let item: SidebarItem
    let badge: String?

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(item.color.gradient)
                .frame(width: 24, height: 24)
                .overlay(Image(systemName: item.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
            Text(item.rawValue).lineLimit(1)
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(item.color.opacity(0.18)))
            }
        }
        .padding(.vertical, 2)
    }
}
