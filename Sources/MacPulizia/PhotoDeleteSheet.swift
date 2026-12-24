import SwiftUI

/// Ultimo controllo prima di passare a Foto la richiesta di eliminazione, e poi il risultato.
struct PhotoDeleteSheet: View {
    @ObservedObject var photos: PhotosModel
    let close: () -> Void
    @State private var hasCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let r = photos.deleteResult { result(r) } else if photos.deleting { waiting } else { review }
        }
        .padding(20)
        .frame(width: 760, height: 640, alignment: .topLeading)
        .interactiveDismissDisabled(photos.deleting)
    }

    // MARK: Controllo

    private var review: some View {
        let chosen = photos.selectedItems
        let bytes = chosen.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let emptied = photos.fullySelectedGroups
        return Group {
            Text("Eliminare \(chosen.count) elementi da Foto?" + (bytes > 0 ? " (\(Fmt.bytes(bytes)))" : "")).font(.title2.bold())
            InfoBox(icon: "exclamationmark.icloud.fill",
                    text: "Con Foto di iCloud spariscono anche da iPhone, iPad e iCloud. Restano circa 30 giorni in «Eliminati di recente» dell'app Foto e da lì si recuperano; poi non più. «Cronologia e ripristino» di Neatnik non può rimetterle.",
                    tint: .red)
            InfoBox(icon: "externaldrive.badge.exclamationmark",
                    text: "Prima serve una copia completa degli originali. Con «Ottimizza spazio» Time Machine da solo non basta: molti originali sono solo su iCloud. In Foto seleziona le foto e usa File → Esporta → Esporta originale non modificato, su un disco esterno.",
                    tint: .orange)
            if emptied > 0 {
                InfoBox(icon: "exclamationmark.triangle",
                        text: emptied == 1 ? "In un gruppo di scatti quasi uguali hai scelto tutte le foto: non ne resterebbe nessuna."
                                           : "In \(emptied) gruppi di scatti quasi uguali hai scelto tutte le foto: non ne resterebbe nessuna.",
                        tint: .orange)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: PhotoTile.side), spacing: 12)], spacing: 12) {
                    ForEach(chosen) { p in
                        PhotoTile(item: p, selected: true, toggle: { photos.toggle(p.id) }, open: { photos.toggle(p.id) })
                    }
                }
                .padding(4)
            }
            .frame(minHeight: 160)
            Toggle("Ho una copia completa degli originali e ho controllato le foto qui sopra.", isOn: $hasCopy)
            HStack {
                Button("Annulla", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                Button(role: .destructive) {
                    photos.deleteSelected()
                } label: {
                    Label("Elimina da Foto (\(chosen.count))…", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!hasCopy || chosen.isEmpty)
            }
        }
    }

    // MARK: Attesa

    private var waiting: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
            Text("Rispondi alla finestra di macOS").font(.title3.bold())
            Text("macOS ti chiede un'ultima conferma prima di eliminare. Se la finestra non compare entro un minuto, premi «Smetti di aspettare».")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Smetti di aspettare") { photos.stopWaiting() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Risultato

    private func result(_ r: PhotosModel.DeleteResult) -> some View {
        Group {
            if r.count > 0 {
                Label(r.count == 1 ? "Eliminato 1 elemento" : "Eliminati \(r.count) elementi", systemImage: "checkmark.circle.fill")
                    .font(.title2.bold()).foregroundStyle(.green)
                InfoBox(icon: "arrow.uturn.backward",
                        text: "Per recuperarli: app Foto → «Eliminati di recente» → Recupera, entro circa 30 giorni."
                            + (r.bytes > 0 ? " Fino ad allora i \(Fmt.bytes(r.bytes)) restano occupati, soprattutto su iCloud." : ""))
            } else {
                Label("Nessuna foto eliminata", systemImage: "info.circle").font(.title2.bold())
                if r.userCancelled { Text("Hai annullato nella finestra di macOS: le foto sono tutte al loro posto.") }
            }
            if r.refused > 0 {
                InfoBox(icon: "lock", text: "\(r.refused) elementi non si possono eliminare da qui, perché Foto non lo permette.", tint: .orange)
            }
            if let e = r.error { InfoBox(icon: "exclamationmark.triangle", text: e, tint: .orange) }
            Spacer()
            HStack { Spacer(); Button("Chiudi", action: close).keyboardShortcut(.defaultAction) }
        }
    }
}
