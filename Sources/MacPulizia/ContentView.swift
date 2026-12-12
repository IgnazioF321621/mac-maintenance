import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview = "Panoramica"
    case duplicates = "Doppioni"
    case large = "File grandi e vecchi"
    case caches = "Cache e residui"
    case apps = "App"
    case photos = "Foto"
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
        } detail: {
            VStack(spacing: 0) {
                ReadOnlyBanner()
                if model.isScanning {
                    ScanProgressBar()
                }
                detailView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        case .safety: SafetyView()
        }
    }
}

struct ReadOnlyBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye")
            Text("Modalità sola lettura: questa versione analizza e basta, non cancella né sposta nulla.")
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
