import SwiftUI
import AppKit

struct PhotosView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                InfoBox(icon: "lock.shield",
                        text: "Per sicurezza questa app non entra mai nella libreria di Foto: con iCloud Foto, modificarla dall'esterno può rovinarla o cancellare foto anche dall'iPhone. Si usano gli strumenti di Foto, che sono sicuri e sincronizzati.",
                        tint: .green)

                Text("Come eliminare le foto doppie").font(.title3.bold())
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Apri l'app Foto (pulsante qui sotto).")
                    Text("2. Nella barra laterale, sotto «Utility», clicca «Duplicati».")
                    Text("3. Controlla i gruppi e clicca «Unisci»: Foto tiene la versione migliore e unisce le informazioni (data, album, parole chiave).")
                    Text("4. Le copie finiscono in «Eliminati di recente», dove restano 30 giorni: se cambi idea le recuperi.")
                }

                Text("Come liberare spazio sul Mac senza perdere foto").font(.title3.bold())
                VStack(alignment: .leading, spacing: 8) {
                    Text("• In Foto → Impostazioni → iCloud, scegli «Ottimizza spazio del Mac»: gli originali restano in iCloud e sul Mac rimangono versioni leggere.")
                    Text("• Controlla l'album «Video»: i video sono di solito ciò che occupa di più.")
                    Text("• Screenshot e foto sfocate: in Foto c'è l'album «Istantanee» (Screenshot) da rivedere.")
                }

                Button {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                } label: {
                    Label("Apri Foto", systemImage: "photo")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }
}
