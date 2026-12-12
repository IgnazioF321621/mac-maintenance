import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DiskBar(disk: model.disk)

                if let r = model.report {
                    Text("Cosa si potrebbe recuperare").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                        SummaryCard(title: "Doppioni", icon: "doc.on.doc",
                                    value: Fmt.bytes(r.duplicatesReclaimable),
                                    subtitle: "\(r.duplicates.count) gruppi di file identici (stesso contenuto)")
                        SummaryCard(title: "File grandi e vecchi", icon: "archivebox",
                                    value: Fmt.bytes(r.oldLargeTotal),
                                    subtitle: "\(r.oldLargeFiles.count) file oltre 100 MB non usati da più di un anno")
                        SummaryCard(title: "Cache e registri", icon: "tray.full",
                                    value: Fmt.bytes(r.cachesTotal),
                                    subtitle: "Dati temporanei che le app ricreano da sole")
                        SummaryCard(title: "File di installazione", icon: "shippingbox",
                                    value: Fmt.bytes(r.installersTotal),
                                    subtitle: "\(r.installers.count) file .dmg / .pkg già usati di solito")
                        SummaryCard(title: "Residui di app", icon: "puzzlepiece.extension",
                                    value: Fmt.bytes(r.leftoversTotal),
                                    subtitle: "\(r.leftovers.count) cartelle di app che sembrano disinstallate")
                        SummaryCard(title: "App poco usate", icon: "square.grid.2x2",
                                    value: Fmt.bytes(r.unusedAppsTotal),
                                    subtitle: "\(r.unusedApps.count) app non aperte da più di 6 mesi")
                        if let trash = r.trashSize {
                            SummaryCard(title: "Cestino", icon: "trash",
                                        value: Fmt.bytes(trash),
                                        subtitle: "Spazio occupato da file già nel Cestino")
                        }
                    }

                    Text("Cosa occupa spazio nella tua cartella Inizio").font(.title3.bold())
                    let maxSize = max(r.homeFolders.first?.size ?? 1, 1)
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
                } else {
                    NeedsScanView().frame(minHeight: 320)
                }
            }
            .padding(24)
        }
    }
}

struct DiskBar: View {
    let disk: DiskInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Macintosh HD", systemImage: "internaldrive").font(.title3.bold())
                Spacer()
                Text("\(Fmt.bytes(disk.available)) liberi su \(Fmt.bytes(disk.total))")
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(disk.used), total: Double(max(disk.total, 1)))
                .tint(usageColor)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var usageColor: Color {
        guard disk.total > 0 else { return .accentColor }
        let ratio = Double(disk.used) / Double(disk.total)
        return ratio > 0.9 ? .red : (ratio > 0.75 ? .orange : .accentColor)
    }
}
