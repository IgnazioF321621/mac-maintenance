import SwiftUI
import AppKit

struct PhotosView: View {
    @ObservedObject var photos: PhotosModel
    @State private var enlarged: PhotoItem?
    @State private var showGuide = false

    var body: some View {
        VStack(spacing: 0) {
            content
            if !photos.selected.isEmpty { bottomBar }
        }
        .sheet(isPresented: $photos.showDelete) { PhotoDeleteSheet(photos: photos) { photos.showDelete = false } }
    }

    private var content: some View {
        LazyList {
            VStack(alignment: .leading, spacing: 14) {
                header
                InfoBox(icon: "lock.shield",
                        text: "L'analisi guarda soltanto, avviene tutta sul Mac e non scarica nulla da iCloud. Si elimina solo quello che scegli tu, dopo due conferme: una di Neatnik e una di macOS. A eliminare è l'app Foto, con lo strumento ufficiale di Apple.",
                        tint: .green)
                if photos.denied { deniedBox }
                if photos.phase == .scanning { progressBox }
                if photos.phase == .ready {
                    summary
                    categoryPicker
                }
            }
            .padding(.bottom, 12)
            if photos.phase == .ready { results }
            guide
        }
        .sheet(item: $enlarged) { PhotoSheet(item: $0) { enlarged = nil } }
    }

    // MARK: Scelta

    private var bottomBar: some View {
        let chosen = photos.selectedItems
        let bytes = chosen.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            Text((chosen.count == 1 ? "1 scelto" : "\(chosen.count) scelti") + (bytes > 0 ? " · \(Fmt.bytes(bytes))" : "")).font(.headline)
            Spacer()
            Button("Deseleziona tutto") { photos.clearSelection() }
            Button {
                photos.openDelete()
            } label: {
                Label("Rivedi ed elimina…", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(photos.phase != .ready)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Intestazione

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: SidebarItem.photos.icon).font(.system(size: 34)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 4) {
                Text("Foto").font(.title2.bold()).foregroundStyle(.white)
                Text("Trova scatti quasi uguali, foto sfocate, screenshot, documenti fotografati e video pesanti.")
                    .foregroundStyle(.white.opacity(0.95))
            }
            Spacer()
            if photos.phase == .scanning {
                Button("Interrompi") { photos.cancel() }.controlSize(.large)
            } else {
                Button(photos.phase == .ready ? "Rifai l'analisi" : "Analizza le foto") { photos.start() }
                    .controlSize(.large)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(SidebarItem.photos.heroGradient))
    }

    private var deniedBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Manca il permesso per vedere le foto", systemImage: "hand.raised.fill").font(.headline).foregroundStyle(.orange)
            Text("Apri le Impostazioni, attiva Neatnik nell'elenco «Foto», poi torna qui e premi «Analizza le foto». Apple non offre un permesso di sola lettura, quindi macOS parla di accesso completo.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Button("Apri Impostazioni") { NSWorkspace.shared.open(PhotoLibrary.settingsURL) }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.08)))
    }

    private var progressBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            if photos.total > 0 {
                Text("Guardo la foto \(photos.done) di \(photos.total)…").font(.callout.bold()).monospacedDigit()
                ProgressView(value: Double(photos.done), total: Double(photos.total))
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Apro la libreria di Foto…").font(.callout.bold()) }
            }
            Text("Puoi continuare a usare il Mac e le altre sezioni.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    // MARK: Riepilogo

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(photos.photoCount) foto e \(photos.videoCount) video" + (photos.totalBytes > 0 ? " · \(Fmt.bytes(photos.totalBytes)) in tutto" : ""))
                .font(.title3.bold())
            if photos.cancelled {
                note("Analisi interrotta: vedi solo le foto guardate finora.")
            }
            if photos.notSeen > 0 {
                note("\(photos.notSeen) foto sono solo su iCloud, senza nemmeno una miniatura sul Mac: non le ho guardate per non scaricarle.")
            }
            if photos.notJudged > 0 {
                note("\(photos.notJudged) foto non si possono giudicare per la nitidezza (miniatura troppo piccola o immagine uniforme).")
            }
            if photos.unknownSize > 0 {
                note("Di \(photos.unknownSize) elementi Foto non comunica il peso: i totali sono per difetto.")
            }
            note("I pesi sono quelli degli originali. Con «Ottimizza spazio» attivo, toglierli libera soprattutto spazio su iCloud e poco sul Mac.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var categoryPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(PhotoCategory.allCases) { c in
                    PhotoCategoryCard(category: c, count: photos.count(c), bytes: photos.bytes(c), selected: photos.category == c) {
                        photos.category = c
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(photos.category.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if photos.category == .similar {
                    Picker("Precisione", selection: $photos.precision) {
                        ForEach(PhotoPrecision.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                }
                if photos.category.canSelectAll, !list.isEmpty {
                    Button("Scegli tutte") { photos.select(list) }.help("Le preferite restano fuori")
                    Button("Nessuna") { photos.deselect(list) }
                }
            }
        }
    }

    // MARK: Elenchi

    @ViewBuilder
    private var results: some View {
        if photos.count(photos.category) == 0 {
            Text("Nulla da segnalare qui. 👍").font(.headline).foregroundStyle(.secondary).padding(.vertical, 24)
        } else if photos.category == .similar {
            ForEach(photos.groups) { g in
                groupRow(g)
                Divider()
            }
        } else {
            // Righe da 5: dentro una pila «pigra» si disegnano solo quelle visibili.
            let rows = stride(from: 0, to: list.count, by: Self.perRow).map { Array(list[$0..<min($0 + Self.perRow, list.count)]) }
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row) { p in tile(p) }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private static let perRow = 5
    private var list: [PhotoItem] { photos.lists[photos.category] ?? [] }

    private func tile(_ p: PhotoItem, best: Bool = false) -> some View {
        PhotoTile(item: p, best: best, selected: photos.selected.contains(p.id), toggle: { photos.toggle(p.id) }, open: { enlarged = p })
    }

    private func groupRow(_ g: PhotoGroup) -> some View {
        let best = g.best
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(g.items.count) scatti · \(Fmt.date(g.items.first?.date))" + (g.extraBytes > 0 ? " · \(Fmt.bytes(g.extraBytes)) oltre a quella consigliata" : ""))
                    .font(.callout.bold())
                Spacer()
                Button("Tieni solo la consigliata") {
                    photos.deselect(g.items)
                    photos.select(g.others)
                }
                .help("Sceglie le altre foto del gruppo, tranne le preferite. Non elimina ancora nulla.")
                Button("Tienile tutte") { photos.deselect(g.items) }
            }
            .controlSize(.small)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(g.items) { p in tile(p, best: p.id == best) }
                }
            }
            .frame(height: PhotoTile.height)
        }
        .padding(.vertical, 8)
    }

    // MARK: Guida

    private var guide: some View {
        DisclosureGroup(isExpanded: $showGuide) {
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Apri Foto e, nella barra laterale sotto «Utility», clicca «Duplicati».")
                Text("2. Controlla i gruppi e clicca «Unisci»: Foto tiene la versione migliore e unisce le informazioni.")
                Text("3. Le copie restano circa 30 giorni in «Eliminati di recente»: se cambi idea le recuperi.")
                Text("Attenzione: con Foto di iCloud, quello che elimini sul Mac sparisce anche da iPhone e iPad.").bold()
                Button {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                } label: {
                    Label("Apri Foto", systemImage: "photo")
                }
            }
            .font(.callout)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Foto doppie identiche: si uniscono dall'app Foto").font(.headline)
        }
        .padding(.top, 18)
    }
}

/// Il riquadro di una categoria: quante sono e quanto pesano.
struct PhotoCategoryCard: View {
    let category: PhotoCategory
    let count: Int
    let bytes: Int64
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Label(category.rawValue, systemImage: category.icon).font(.callout.bold())
                Text(category == .similar ? "\(count) gruppi" : "\(count)").font(.title3.bold()).monospacedDigit()
                Text(bytes > 0 ? Fmt.bytes(bytes) : " ").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Un'immagine della libreria, solo se è già sul Mac.
struct LocalPhoto: View {
    let id: String
    let side: CGFloat
    @State private var image: CGImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else if loaded {
                VStack(spacing: 4) {
                    Image(systemName: "icloud").font(.title2)
                    Text("Solo su iCloud").font(.caption2)
                }
                .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: id) {
            let id = self.id, side = self.side
            let found = await withCheckedContinuation { c in
                Self.queue.addOperation { c.resume(returning: PhotoLibrary.localImage(id: id, side: side)) }
            }
            guard !Task.isCancelled else { return }
            image = found
            loaded = true
        }
    }

    /// Poche richieste insieme, così scorrere in fretta non riempie il Mac di lavori in attesa.
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 6
        q.qualityOfService = .userInitiated
        return q
    }()
}

struct PhotoTile: View {
    let item: PhotoItem
    var best = false
    var selected = false
    var toggle: (() -> Void)? = nil
    let open: () -> Void
    static let side: CGFloat = 150
    static let height: CGFloat = 202

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: open) {
                LocalPhoto(id: item.id, side: Self.side * 2)
                    .frame(width: Self.side, height: Self.side)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(best ? Color.green : Color.primary.opacity(0.1), lineWidth: best ? 3 : 1))
                    .overlay(alignment: .topLeading) { badges.padding(6) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(selected ? "Scelta per l'eliminazione" : "Guarda più grande")
            .overlay(alignment: .topTrailing) {
                if let toggle {
                    Button(action: toggle) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(.white, selected ? Color.accentColor : Color.black.opacity(0.35))
                            .shadow(radius: 1)
                            .padding(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(selected ? "Togli dalla scelta" : "Scegli per eliminarla")
                }
            }
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
            Text(PhotoTile.details(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: Self.side, height: Self.height, alignment: .top)
    }

    private var badges: some View {
        HStack(spacing: 4) {
            if best { badge("star.fill", .green).help("Quella che terrei") }
            if item.favorite { badge("heart.fill", .pink).help("È tra le preferite") }
            if item.isVideo { badge("play.fill", .black.opacity(0.6)) }
        }
    }

    private func badge(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.caption2.bold()).foregroundStyle(.white).padding(5).background(Circle().fill(color))
    }

    static func details(_ p: PhotoItem) -> String {
        var parts = [Fmt.date(p.date)]
        if p.isVideo { parts.append(Duration.seconds(p.duration.rounded()).formatted(.time(pattern: .minuteSecond))) }
        if let b = p.bytes { parts.append(Fmt.bytes(b)) }
        return parts.joined(separator: " · ")
    }
}

/// La foto ingrandita, con i dati per ritrovarla nell'app Foto.
struct PhotoSheet: View {
    let item: PhotoItem
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            LocalPhoto(id: item.id, side: 1600)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline).textSelection(.enabled)
                    Text(PhotoTile.details(item) + " · \(item.width)×\(item.height)").font(.caption).foregroundStyle(.secondary)
                    Text("Se appare poco nitida, può essere solo la miniatura: l'originale è su iCloud. Per ritrovarla in Foto, cerca il nome del file.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Chiudi", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 860, height: 640)
    }
}
