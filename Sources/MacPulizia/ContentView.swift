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
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
            .safeAreaInset(edge: .bottom) {
                Text("Neatnik · versione \(AppInfo.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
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
