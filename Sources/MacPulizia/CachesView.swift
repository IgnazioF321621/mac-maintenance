import SwiftUI

struct CachesView: View {
    @EnvironmentObject var model: AppModel
    @State private var showAllCaches = false

    var body: some View {
        if let r = model.report {
            LazyList {
                Group {
                    InfoBox(icon: "info.circle",
                            text: "Le cache sono file temporanei: le app li ricreano quando servono, quindi in futuro si potranno svuotare senza perdere dati. I «residui» sono cartelle che sembrano di app non più installate: il riconoscimento è prudente ma non perfetto, quindi andranno sempre controllati uno per uno.")
                }

                Group {
                    ListSectionHeader(title: "Cache delle app · \(Fmt.bytes(r.caches.reduce(0) { $0 + $1.size }))")
                    Text("Le cache di macOS (com.apple…) non sono selezionabili, per prudenza. Prima di pulire chiudi le app: le cache di app aperte vengono saltate.")
                        .font(.caption).foregroundStyle(.secondary)
                    SelectAllButtons(urls: r.caches.map { $0.url })
                    ForEach(showAllCaches ? r.caches : Array(r.caches.prefix(15))) { item in
                        HStack { SelectBox(url: item.url); SizedItemRow(item: item) }
                    }
                    if r.caches.count > 15 {
                        Button(showAllCaches ? "Mostra meno" : "Mostra tutte (\(r.caches.count))") { showAllCaches.toggle() }
                    }
                }

                Group {
                    ListSectionHeader(title: "Registri di sistema delle app (log)")
                    SizedItemRow(item: SizedItem(name: "Log", url: Safety.home.appendingPathComponent("Library/Logs"), size: r.logsSize))
                }

                Group {
                    ListSectionHeader(title: "File di installazione (.dmg, .pkg) · \(Fmt.bytes(r.installersTotal))")
                    if r.installers.isEmpty {
                        Text("Nessuno trovato.").foregroundStyle(.secondary)
                    }
                    ForEach(r.installers) { f in
                        HStack { SelectBox(url: f.url); FileRow(file: f) }
                    }
                }

                Group {
                    ListSectionHeader(title: "Residui di app disinstallate · \(Fmt.bytes(r.leftoversTotal))")
                    if r.leftovers.isEmpty {
                        Text("Nessun residuo evidente.").foregroundStyle(.secondary)
                    }
                    if !r.leftovers.isEmpty {
                        InfoBox(icon: "questionmark.circle",
                                text: "Questi sono indizi, non certezze: l'app li segnala perché nessuna app installata ha un nome simile. Seleziona solo quelli che riconosci come appartenenti ad app che hai tolto. Se hai dubbi, lasciali: nel peggiore dei casi li ripristini dalla Cronologia.",
                                tint: .orange)
                    }
                    ForEach(r.leftovers) { item in
                        HStack { SelectBox(url: item.url); SizedItemRow(item: item) }
                    }
                }

                Group {
                    ListSectionHeader(title: "Backup di iPhone / iPad")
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

                Group {
                    ListSectionHeader(title: "Cestino")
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
