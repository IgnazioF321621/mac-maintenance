import SwiftUI
import AppKit

struct SafetyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        LazyList {
            StepColumn {
                if model.fullDiskAccess {
                    StepHero(.done, .green, "Tutto a posto", "Neatnik può vedere quello che serve. Nulla si sposta senza la tua conferma.")
                } else {
                    StepHero(.icon(SidebarItem.safety.icon), SidebarItem.safety.color, "Manca un permesso", "Senza «Accesso completo al disco» non vedo la posta, il Cestino e i backup di iPhone. Nelle Impostazioni accendi l'interruttore accanto a Neatnik.") {
                        BigButton("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                        Button("L'ho acceso, ricontrolla") { model.refreshPermissions() }.controlSize(.large)
                    }
                }
                Fold("Il permesso non si accende?", icon: "wrench.and.screwdriver") {
                    text("Se Neatnik non è nell'elenco, clicca «+» e sceglilo dalla cartella Applicazioni.")
                    text("Se l'interruttore è acceso ma qui manca ancora, togli Neatnik con «−», rimettilo con «+», poi chiudi e riapri l'app.")
                    text("Dalla versione 27.3 macOS può farti scegliere solo alcune cartelle: per la sezione «Mail» serve almeno quella di Mail.")
                    if model.fullDiskAccess {
                        Button("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                    }
                }
                Fold("Le regole di sicurezza", icon: "checkmark.shield", tint: SidebarItem.safety.color) {
                    rule("eye", "L'analisi legge soltanto. Si sposta qualcosa solo dopo che l'hai selezionato e confermato nella finestra di revisione.")
                    rule("xmark.shield", "Non analizza mai le cartelle di sistema di macOS né il Portachiavi (password).")
                    rule("photo", "Non apre mai i file dentro la libreria di Foto. La sezione «Foto» usa lo strumento ufficiale di Apple e non scarica nulla da iCloud. Elimina solo le foto che scegli, dopo la conferma di macOS: restano circa 30 giorni in «Eliminati di recente» dell'app Foto.")
                    rule("icloud", "Salta i file di iCloud che non sono scaricati sul Mac, così l'analisi non scarica nulla e non consuma spazio.")
                    rule("arrow.uturn.backward", "Niente viene eliminato definitivamente: tutto va nel Cestino e un registro permette di rimetterlo al suo posto (sezione «Cronologia e ripristino»).")
                    rule("externaldrive", "I dischi esterni si guardano solo quando li scegli tu, e i file restano sul loro disco. Mai i backup di Time Machine, i dischi di rete o di sola lettura, né i dati di sistema di altri computer. Per ripristinare serve lo stesso disco collegato.")
                    rule("square.stack", "Nei doppioni resta sempre almeno una copia. Le app Apple, le app aperte e i dati di macOS non si possono rimuovere.")
                    rule("externaldrive.badge.timemachine", "Prima di ogni pulizia l'app controlla quando hai fatto l'ultimo backup con Time Machine e ti avvisa se è vecchio.")
                }
                Fold("Le finestre «Neatnik vuole accedere a…»", icon: "macwindow") {
                    text("Durante la prima analisi macOS può chiederti il permesso per Scrivania, Documenti e Download. Puoi rispondere «Consenti»: l'app li legge per misurare lo spazio e trovare doppioni.")
                }
            }
            .motion(value: model.fullDiskAccess)
        }
    }

    private func text(_ t: String) -> some View {
        Text(t).font(.callout).fixedSize(horizontal: false, vertical: true).frame(minWidth: 380, alignment: .leading)
    }

    private func rule(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.green)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
