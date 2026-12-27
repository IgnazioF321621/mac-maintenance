import SwiftUI
import AppKit

struct SafetyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Le regole di sicurezza di Neatnik").font(.title3.bold())
                VStack(alignment: .leading, spacing: 8) {
                    rule("eye", "L'analisi legge soltanto. Si sposta qualcosa solo dopo che l'hai selezionato e confermato nella finestra di revisione.")
                    rule("xmark.shield", "Non analizza mai le cartelle di sistema di macOS né il Portachiavi (password).")
                    rule("photo", "Non apre mai i file dentro la libreria di Foto. La sezione «Foto» usa lo strumento ufficiale di Apple e non scarica nulla da iCloud. Elimina solo le foto che scegli, dopo la conferma di macOS: restano circa 30 giorni in «Eliminati di recente» dell'app Foto.")
                    rule("icloud", "Salta i file di iCloud che non sono scaricati sul Mac, così l'analisi non scarica nulla e non consuma spazio.")
                    rule("arrow.uturn.backward", "Niente viene eliminato definitivamente: tutto va nel Cestino e un registro permette di rimetterlo al suo posto (sezione «Cronologia e ripristino»).")
                    rule("externaldrive", "I dischi esterni si guardano solo quando li scegli tu, e i file restano sul loro disco. Mai i backup di Time Machine, i dischi di rete o di sola lettura, né i dati di sistema di altri computer. Per ripristinare serve lo stesso disco collegato.")
                    rule("square.stack", "Nei doppioni resta sempre almeno una copia. Le app Apple, le app aperte e i dati di macOS non si possono rimuovere.")
                    rule("externaldrive.badge.timemachine", "Prima di ogni pulizia l'app controlla quando hai fatto l'ultimo backup con Time Machine e ti avvisa se è vecchio.")
                }

                Divider()

                Text("Accesso completo al disco").font(.title3.bold())
                HStack(spacing: 10) {
                    Image(systemName: model.fullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(model.fullDiskAccess ? Color.green : Color.orange)
                        .font(.title2)
                    Text(model.fullDiskAccess ? "Attivo: l'analisi può vedere tutto." : "Non attivo: l'analisi funziona, ma alcune parti (Cestino, backup di iPhone, alcune cache) restano escluse.")
                }
                Text("È facoltativo, tranne che per la sezione «Mail». Serve solo a leggere alcune cartelle che macOS protegge. Per attivarlo:")
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Clicca «Apri Impostazioni» qui sotto.")
                    Text("2. Nell'elenco «Accesso completo al disco» attiva l'interruttore accanto a «Neatnik» (se non c'è, clicca «+» e scegli Neatnik dalla cartella Applicazioni).")
                    Text("3. macOS ti chiederà di chiudere e riaprire l'app: fallo, poi torna qui e clicca «Ricontrolla».")
                    Text("Se resta «Non attivo» ma nell'elenco l'interruttore è acceso, togli Neatnik con «−» e rimettilo con «+». Dalla versione 27.3 macOS può farti scegliere solo alcune cartelle: per la sezione «Mail» serve almeno quella di Mail.")
                }
                .font(.callout)
                HStack {
                    Button("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                        .buttonStyle(.borderedProminent)
                    Button("Ricontrolla") { model.refreshPermissions() }
                }

                Divider()

                Text("Le finestre «Neatnik vuole accedere a…»").font(.title3.bold())
                Text("Durante la prima analisi macOS potrebbe chiederti il permesso per Scrivania, Documenti e Download. Puoi rispondere «Consenti»: l'app li legge solo per misurare lo spazio e trovare doppioni.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }

    private func rule(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.green)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
