import SwiftUI
import AppKit

/// Ultimo passaggio prima di spostare qualcosa nel Cestino.
struct ReviewSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let result = model.lastResult {
                resultView(result)
            } else if model.isCleaning {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Sposto nel Cestino…").font(.headline)
                    Text(model.cleaningProgress).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                reviewView
            }
        }
        .padding(20)
        .frame(width: 760, height: 620)
    }

    // MARK: Revisione

    private var reviewView: some View {
        let items = model.selectedItems
        let iCloudCount = items.filter { $0.isInICloud }.count
        let appCount = items.filter { $0.category == .app }.count
        let violations = model.duplicateViolations
        return VStack(alignment: .leading, spacing: 12) {
            Text("Controlla prima di procedere").font(.title2.bold())
            Text("\(items.count) elementi · \(Fmt.bytes(model.selectedSize)). Verranno spostati nel Cestino, non eliminati: potrai rimetterli al loro posto dalla sezione «Cronologia e ripristino» finché non svuoti il Cestino.")
                .fixedSize(horizontal: false, vertical: true)

            backupBox

            if iCloudCount > 0 {
                InfoBox(icon: "icloud",
                        text: "\(iCloudCount) elementi sono in iCloud Drive: spariranno anche dagli altri dispositivi. Se cambi idea li ripristini da qui, oppure da iCloud.com (Eliminati di recente, 30 giorni).",
                        tint: .orange)
            }
            if let disk = items.lazy.compactMap(\.diskName).first {
                InfoBox(icon: "externaldrive",
                        text: "\(items.filter { $0.diskName != nil }.count) elementi sono su un disco esterno («\(disk)»): vanno nel Cestino di quel disco. Tienilo collegato fino alla fine, e anche per ripristinare o per svuotare il Cestino. Time Machine di solito non copia i dischi esterni: se è l'unica copia, controlla bene.",
                        tint: .orange)
            }
            if appCount > 0 {
                InfoBox(icon: "app.badge",
                        text: "Stai rimuovendo \(appCount) app. Chiudile prima di continuare: le app aperte vengono saltate. Le app scaricate dall'App Store si possono reinstallare gratis.",
                        tint: .orange)
            }
            if !violations.isEmpty {
                InfoBox(icon: "xmark.octagon",
                        text: "In \(violations.count) gruppi di doppioni hai selezionato tutte le copie. Lasciane almeno una per gruppo per poter continuare.",
                        tint: .red)
            }

            LazyList {
                ForEach(CleanupCategory.allCases, id: \.self) { cat in
                    let rows = items.filter { $0.category == cat }
                    if !rows.isEmpty {
                        Group {
                            ListSectionHeader(title: "\(cat.rawValue) · \(rows.count) · \(Fmt.bytes(rows.reduce(0) { $0 + $1.size }))")
                            ForEach(rows) { item in
                                HStack(alignment: .top, spacing: 8) {
                                    SelectBox(url: item.url)
                                    FileIcon(url: item.url)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Text(Fmt.shortPath(item.url.deletingLastPathComponent()))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(Fmt.bytes(item.size)).monospacedDigit()
                                    RevealButton(url: item.url)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 200)

            Toggle("Ho controllato l'elenco e ho capito che gli elementi andranno nel Cestino.", isOn: $understood)

            HStack {
                Button("Annulla") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    model.startCleanup()
                } label: {
                    Label("Sposta nel Cestino (\(items.count))", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!understood || items.isEmpty || !violations.isEmpty)
            }
        }
    }

    private var backupBox: some View {
        Group {
            if !model.backupChecked {
                InfoBox(icon: "clock", text: "Controllo l'ultimo backup di Time Machine…")
            } else if let date = model.lastBackup, date > Date().addingTimeInterval(-7 * 86_400) {
                InfoBox(icon: "checkmark.circle", text: "Ultimo backup Time Machine: \(Fmt.ago(date)). Bene.", tint: .green)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    InfoBox(icon: "externaldrive.badge.exclamationmark",
                            text: model.lastBackup.map { "L'ultimo backup Time Machine risale a \(Fmt.ago($0)). Ti consiglio di farne uno adesso prima di pulire." }
                                ?? "Non trovo un backup Time Machine recente (oppure serve l'Accesso completo al disco per vederlo). Ti consiglio di farne uno prima di pulire.",
                            tint: .orange)
                    Button("Apri le impostazioni di Time Machine") { NSWorkspace.shared.open(TimeMachine.settingsURL) }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: Risultato

    private func resultView(_ result: CleanupResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Fatto", systemImage: "checkmark.circle.fill").font(.title2.bold()).foregroundStyle(Color.green)
            Text("\(result.moved.count) elementi spostati nel Cestino (\(Fmt.bytes(result.movedSize))).")
            InfoBox(icon: "info.circle",
                    text: "Lo spazio si libera davvero quando svuoti il Cestino. Ti consiglio di aspettare qualche giorno di uso normale: se tutto funziona, svuotalo dal Finder. Fino ad allora puoi ripristinare tutto da «Cronologia e ripristino».")
            if !result.failed.isEmpty {
                Text("\(result.failed.count) elementi non spostati, per sicurezza:").font(.headline)
                LazyList {
                    ForEach(result.failed) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.item.url.lastPathComponent)
                            Text(f.reason).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
            } else {
                Spacer()
            }
            HStack {
                Spacer()
                Button("Chiudi") {
                    model.lastResult = nil
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
