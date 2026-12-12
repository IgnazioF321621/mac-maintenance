import SwiftUI

struct CachesView: View {
    @EnvironmentObject var model: AppModel
    @State private var showAllCaches = false

    var body: some View {
        if let r = model.report {
            List {
                Section {
                    InfoBox(icon: "info.circle",
                            text: "Le cache sono file temporanei: le app li ricreano quando servono, quindi in futuro si potranno svuotare senza perdere dati. I «residui» sono cartelle che sembrano di app non più installate: il riconoscimento è prudente ma non perfetto, quindi andranno sempre controllati uno per uno.")
                }

                Section("Cache delle app · \(Fmt.bytes(r.caches.reduce(0) { $0 + $1.size }))") {
                    ForEach(showAllCaches ? r.caches : Array(r.caches.prefix(15))) { SizedItemRow(item: $0) }
                    if r.caches.count > 15 {
                        Button(showAllCaches ? "Mostra meno" : "Mostra tutte (\(r.caches.count))") { showAllCaches.toggle() }
                    }
                }

                Section("Registri di sistema delle app (log)") {
                    SizedItemRow(item: SizedItem(name: "Log", url: Safety.home.appendingPathComponent("Library/Logs"), size: r.logsSize))
                }

                Section("File di installazione (.dmg, .pkg) · \(Fmt.bytes(r.installersTotal))") {
                    if r.installers.isEmpty {
                        Text("Nessuno trovato.").foregroundStyle(.secondary)
                    }
                    ForEach(r.installers) { FileRow(file: $0) }
                }

                Section("Residui di app disinstallate · \(Fmt.bytes(r.leftoversTotal))") {
                    if r.leftovers.isEmpty {
                        Text("Nessun residuo evidente.").foregroundStyle(.secondary)
                    }
                    ForEach(r.leftovers) { SizedItemRow(item: $0) }
                }

                Section("Backup di iPhone / iPad") {
                    if !r.deviceBackupsReadable {
                        Text("Non leggibili: serve «Accesso completo al disco».").foregroundStyle(.secondary)
                    } else if r.deviceBackups.isEmpty {
                        Text("Nessun backup locale.").foregroundStyle(.secondary)
                    } else {
                        InfoBox(icon: "exclamationmark.triangle",
                                text: "I backup sono importanti. Si gestiscono dal Finder (seleziona il dispositivo nella barra laterale → Gestisci backup). Valuta di eliminare solo quelli di dispositivi che non hai più.",
                                tint: .orange)
                        ForEach(r.deviceBackups) { SizedItemRow(item: $0) }
                    }
                }

                Section("Cestino") {
                    if let t = r.trashSize {
                        HStack {
                            Label("Cestino", systemImage: "trash")
                            Spacer()
                            Text(Fmt.bytes(t)).monospacedDigit()
                        }
                    } else {
                        Text("Non misurabile senza «Accesso completo al disco».").foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            NeedsScanView()
        }
    }
}
