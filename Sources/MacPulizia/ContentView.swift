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
/// e in fondo lo spazio libero sul disco. Fatta a mano (niente List: su macOS 27 le tabelle si chiudono).
struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: SidebarItem?
    @State private var disk: (free: Int64, total: Int64)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                header
                ForEach(SidebarItem.groups) { g in
                    Text(g.title.uppercased())
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    ForEach(g.items) { item in
                        SidebarRow(item: item, selected: (selection ?? .overview) == item, badge: badge(item)) {
                            selection = item
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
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

struct SidebarRow: View {
    let item: SidebarItem
    let selected: Bool
    let badge: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(item.color.gradient)
                    .frame(width: 24, height: 24)
                    .overlay(Image(systemName: item.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                    .shadow(color: item.color.opacity(0.35), radius: selected ? 3 : 0, y: 1)
                Text(item.rawValue)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.25) : item.color.opacity(0.15)))
                        .foregroundStyle(selected ? Color.primary : item.color)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : (hover ? Color.primary.opacity(0.06) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                SafetyBanner()
                if model.isScanning {
                    ScanProgressBar()
                }
                detailView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !model.selected.isEmpty {
                    SelectionBar()
                }
            }
            .sheet(isPresented: $model.showReview) {
                ReviewSheet().environmentObject(model)
            }
            .navigationTitle((selection ?? .overview).rawValue)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if model.isScanning {
                        Button {
                            model.cancelScan()
                        } label: {
                            Label("Interrompi", systemImage: "stop.circle")
                        }
                    } else {
                        Button {
                            model.startScan()
                        } label: {
                            Label(model.report == nil ? "Avvia analisi" : "Rifai analisi", systemImage: "magnifyingglass")
                        }
                        .help("Analizza il Mac senza modificare nulla")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .overview {
        case .overview: OverviewView()
        case .duplicates: DuplicatesView()
        case .large: LargeFilesView()
        case .caches: CachesView()
        case .apps: AppsView()
        case .photos: PhotosView()
        case .organize: OrganizeView(org: model.organizer)
        case .compress: CompressView(comp: model.compressor)
        case .rename: RenameView(ren: model.renamer)
        case .health: HealthView()
        case .startup: StartupView()
        case .folderIcons: FolderIconsView()
        case .history: HistoryView()
        case .safety: SafetyView()
        }
    }
}

struct SafetyBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield")
            Text("Nulla viene toccato senza la tua conferma. Ciò che scegli va nel Cestino e si può ripristinare da «Cronologia e ripristino».")
                .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.green.opacity(0.15))
    }
}

struct ScanProgressBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.phase).font(.callout.bold())
                Text(model.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }
}

struct SelectionBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            Text("\(model.selected.count) elementi selezionati · \(Fmt.bytes(model.selectedSize))").font(.headline)
            Spacer()
            Button("Deseleziona tutto") { model.selected.removeAll() }
            Button {
                model.openReview()
            } label: {
                Label("Rivedi e sposta nel Cestino…", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isScanning || model.isCleaning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

enum AppInfo {
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
