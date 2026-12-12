import SwiftUI
import AppKit

struct SafetyView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Le regole di sicurezza di Pulizia Mac").font(.title3.bold())
                VStack(alignment: .leading, spacing: 8) {
                    rule("eye", "Questa versione legge soltanto: non cancella, non sposta e non modifica nessun file.")
                    rule("xmark.shield", "Non analizza mai le cartelle di sistema di macOS né il Portachiavi (password).")
                    rule("photo", "Non entra mai nella libreria di Foto: per le foto doppie si usa l'album Duplicati di Foto.")
                    rule("icloud", "Salta i file di iCloud che non sono scaricati sul Mac, così l'analisi non scarica nulla e non consuma spazio.")
                    rule("arrow.uturn.backward", "Nelle prossime versioni ogni pulizia sarà reversibile: i file andranno nel Cestino o in una cartella di quarantena, con un registro per ripristinarli.")
                    rule("externaldrive.badge.timemachine", "Prima di qualsiasi pulizia ti verrà chiesto di fare un backup con Time Machine.")
                }

                Divider()

                Text("Accesso completo al disco").font(.title3.bold())
                HStack(spacing: 10) {
                    Image(systemName: model.fullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(model.fullDiskAccess ? Color.green : Color.orange)
                        .font(.title2)
                    Text(model.fullDiskAccess ? "Attivo: l'analisi può vedere tutto." : "Non attivo: l'analisi funziona, ma alcune parti (Cestino, backup di iPhone, alcune cache) restano escluse.")
                }
                Text("È facoltativo. Serve solo a leggere alcune cartelle che macOS protegge. Per attivarlo:")
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Clicca «Apri Impostazioni» qui sotto.")
                    Text("2. Nell'elenco «Accesso completo al disco» attiva l'interruttore accanto a «Pulizia Mac» (se non c'è, clicca «+» e scegli Pulizia Mac dalla cartella Applicazioni).")
                    Text("3. macOS ti chiederà di chiudere e riaprire l'app: fallo, poi torna qui e clicca «Ricontrolla».")
                }
                .font(.callout)
                HStack {
                    Button("Apri Impostazioni") { NSWorkspace.shared.open(Safety.fullDiskAccessSettingsURL) }
                        .buttonStyle(.borderedProminent)
                    Button("Ricontrolla") { model.refreshPermissions() }
                }

                Divider()

                Text("Le finestre «Pulizia Mac vuole accedere a…»").font(.title3.bold())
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
