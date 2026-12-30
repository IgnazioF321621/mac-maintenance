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
    case mail = "Mail"
    case compress = "Comprimi"
    case convert = "Converti"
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
        case .mail: return "envelope"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .convert: return "arrow.triangle.2.circlepath"
        case .rename: return "character.cursor.ibeam"
        case .health: return "heart.text.square"
        case .startup: return "power.circle"
        case .folderIcons: return "paintpalette"
        case .history: return "clock.arrow.circlepath"
        case .safety: return "lock.shield"
        }
    }

    /// Colore della sezione: è quello dell'intestazione dentro la pagina.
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
        case .mail: return Color(red: 0.16, green: 0.45, blue: 0.80)
        case .compress: return .green
        case .convert: return .cyan
        case .rename: return .purple
        case .folderIcons: return Color(red: 0.12, green: 0.62, blue: 0.55)
        case .history: return .gray
        case .safety: return Color(red: 0.2, green: 0.55, blue: 0.35)
        }
    }

    /// Le voci divise in gruppi, come in CleanMyMac.
    struct MenuSection: Identifiable { var id: String { title }; let title: String; let items: [SidebarItem] }
    static let groups: [MenuSection] = [
        MenuSection(title: "Analisi", items: [.overview, .health, .duplicates, .large, .caches, .apps, .startup, .photos]),
        MenuSection(title: "Riordino", items: [.organize, .mail, .rename, .compress, .convert, .folderIcons]),
        MenuSection(title: "Sicurezza", items: [.history, .safety]),
    ]
}

/// Lo sfondo dell'intestazione di ogni sezione ha lo stesso colore della sua icona nella barra laterale (1.10.1).
extension SidebarItem {
    var heroColors: [Color] {
        switch self {
        case .organize: return [MoveShowView.claudeOrange, Color(red: 0.80, green: 0.33, blue: 0.45)]
        case .rename: return [.purple, Color(red: 0.42, green: 0.24, blue: 0.72)]
        case .health: return [.pink, Color(red: 0.80, green: 0.24, blue: 0.44)]
        case .startup: return [.red, Color(red: 0.76, green: 0.20, blue: 0.30)]
        // Giallo più scuro: sul giallo pieno il testo bianco non si legge.
        case .photos: return [Color(red: 0.88, green: 0.60, blue: 0.05), Color(red: 0.78, green: 0.42, blue: 0.08)]
        case .folderIcons: return [color, Color(red: 0.05, green: 0.45, blue: 0.47)]
        default: return [color, color.opacity(0.85)]
        }
    }
    var heroGradient: LinearGradient {
        LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Barra laterale: intestazione con l'icona, voci a gruppi e spazio recuperabile. Lo spazio libero sul disco
/// sta nella Panoramica (2.0). Qui la List va bene: è la stessa barra statica usata fino alla 1.0.2
/// senza problemi (i crash di macOS 27 riguardano le liste di dati che cambiano, non questa).
struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: SidebarItem?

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
                            .modifier(SidebarDropTarget(item: item) { urls in
                                // Rilasciando su una voce si apre quella sezione con i file già dentro.
                                selection = item
                                model.handleDrop(urls, for: item)
                            })
                            .tag(item)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { footer }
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
            savedRow
            Text("Versione \(AppInfo.version)").font(.caption2).foregroundStyle(.tertiary)
            UpdateFooter()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.bar)
    }

    /// Il totale di spazio liberato finora con Neatnik (dal registro).
    @ViewBuilder
    private var savedRow: some View {
        let saved = SpaceSaved.total(model.log)
        if saved > 0 {
            HStack(spacing: 6) {
                Image(systemName: "leaf.fill").foregroundStyle(.secondary)
                Text("Liberati con Neatnik").font(.caption.bold())
                Spacer()
                Text(Fmt.bytes(saved)).font(.caption.bold()).monospacedDigit()
                    .rolling(saved)
            }
            .help("Tutto lo spazio recuperato finora: file messi nel Cestino, compressi o convertiti"
                  + (SpaceSaved.since(model.log).map { ", dal \($0.formatted(date: .long, time: .omitted))" } ?? "")
                  + ". Quello che hai ripristinato non si conta. I file nel Cestino liberano spazio quando il Cestino si svuota.")
        }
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
}

/// Una voce della barra laterale: icona, nome e spazio recuperabile.
struct SidebarLabel: View {
    let item: SidebarItem
    let badge: String?

    var body: some View {
        HStack(spacing: 9) {
            // Un solo colore per tutte (2.0): il colore forte resta per ciò che conta nella Panoramica.
            Image(systemName: item.icon).font(.system(size: 14, weight: .medium)).frame(width: 24, height: 24)
            Text(item.rawValue).lineLimit(1)
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
            }
        }
        .padding(.vertical, 2)
    }
}

struct ContentView: View {
    /// Dati finti per la prova dell'interfaccia (nil = dati veri).
    var demo: DashInput? = nil
    @EnvironmentObject var model: AppModel
    @State private var selection: SidebarItem? = .overview
    @ObservedObject private var preview = PreviewCenter.shared
    @State private var showFeedback = false

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                // Nella Panoramica la stessa frase sta accanto al suggerimento.
                if (selection ?? .overview) != .overview { SafetyBanner(photos: selection == .photos, mail: selection == .mail) }
                if model.isScanning {
                    ScanProgressBar()
                }
                ReadIssueBanner()
                detailView
                    .modifier(Arrive())
                    .id(selection ?? .overview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fileDrop(hint: (selection ?? .overview).dropHint) { urls in
                        model.handleDrop(urls, for: selection ?? .overview)
                    }
                    .sheet(item: $preview.request) { r in
                        PreviewSheet(request: r) { preview.request = nil }
                    }
                if !model.selected.isEmpty {
                    SelectionBar().transition(.bar)
                }
                if !preview.basket.isEmpty {
                    CompareBar().transition(.bar)
                }
            }
            .motion(value: model.selected.isEmpty)
            .motion(value: preview.basket.isEmpty)
            .sheet(isPresented: $model.showReview) {
                ReviewSheet().environmentObject(model)
            }
            .onAppear {
                model.openSaved()
                if DashStore.live { model.mail.startAuto() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshDisk() }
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
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showFeedback = true
                    } label: {
                        Label("Invia feedback", systemImage: "ladybug")
                    }
                    .help("Invia il tuo feedback: cosa non va o un'idea")
                }
            }
        }
        .sheet(isPresented: $showFeedback) {
            FeedbackSheet(section: (selection ?? .overview).rawValue) { showFeedback = false }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .overview {
        case .overview: OverviewView(demo: demo) { selection = $0 }
        case .duplicates: DuplicatesView()
        case .large: LargeFilesView()
        case .caches: CachesView()
        case .apps: AppsView()
        case .photos: PhotosView(photos: model.photos)
        case .organize: OrganizeView(org: model.organizer)
        case .mail: MailView(mail: model.mail)
        case .compress: CompressView(comp: model.compressor)
        case .convert: ConvertView(conv: model.converter)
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
    /// Le foto non passano dal Cestino né dalla Cronologia di Neatnik.
    var photos = false
    /// Le mail si spostano dentro Mail e si annullano dalla sezione stessa.
    var mail = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield")
            Text("Nulla si sposta senza la tua conferma, e si può tornare indietro.")
            Spacer()
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.green.opacity(0.08))
        .help(mail ? "I riordini della posta si annullano da «Opzioni», in questa sezione."
              : photos ? "Le foto eliminate restano circa 30 giorni in «Eliminati di recente» dell'app Foto."
              : "Ciò che scegli va nel Cestino e si ripristina da «Cronologia e ripristino».")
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
            Text("\(Fmt.count(model.selected.count, "scelto", "scelti")) · \(Fmt.bytes(model.selectedSize))").font(.headline).monospacedDigit().rolling(model.selected.count)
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
