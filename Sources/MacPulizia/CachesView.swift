import SwiftUI

/// Cache e residui: un gruppo alla volta. Gli altri restano chiusi, con il loro peso accanto.
struct CachesView: View {
    @EnvironmentObject var model: AppModel
    @State private var open: Part?
    @State private var showAllCaches = false

    enum Part { case caches, installers, leftovers, others }

    init(open: Part? = nil) { _open = State(initialValue: open) }

    var body: some View {
        if let r = model.report {
            let total = r.caches.reduce(Int64(0)) { $0 + $1.size } + r.installersTotal + r.leftoversTotal
            LazyList {
                VStack(alignment: .leading, spacing: 10) {
                    StepTitle(.caches, "\(Fmt.bytes(total)) che forse non servono", "Apri un gruppo e spunta che cosa togliere.")
                    HowItWorks(text: "Le cache sono file temporanei: le app li ricreano quando servono. Quelle di macOS (com.apple…) non si possono scegliere, per prudenza, e quelle delle app aperte vengono saltate: prima chiudi le app. I «residui» sono indizi, non certezze: sono cartelle di app che non trovo più installate.")
                }
                .padding(.bottom, 10)

                header(.caches, "Cache delle app", "internaldrive", Fmt.bytes(r.caches.reduce(0) { $0 + $1.size }))
                if open == .caches {
                    SelectAllButtons(urls: r.caches.map { $0.url }).padding(.leading, 34).padding(.bottom, 6)
                    ForEach(showAllCaches ? r.caches : Array(r.caches.prefix(15))) { item in
                        HStack { SelectBox(url: item.url); SizedItemRow(item: item) }.padding(.leading, 34)
                    }
                    if r.caches.count > 15 {
                        Button(showAllCaches ? "Mostra meno" : "Mostra tutte (\(Fmt.number(r.caches.count)))") { showAllCaches.toggle() }
                            .buttonStyle(.link).padding(.leading, 34).padding(.vertical, 6)
                    }
                }
                Divider()

                header(.installers, "File di installazione", "shippingbox", Fmt.bytes(r.installersTotal))
                if open == .installers {
                    if r.installers.isEmpty { empty("Nessuno trovato.") }
                    ForEach(r.installers) { f in
                        HStack { SelectBox(url: f.url); FileRow(file: f) }.padding(.leading, 34)
                    }
                }
                Divider()

                header(.leftovers, "Residui di app tolte", "puzzlepiece.extension", Fmt.bytes(r.leftoversTotal))
                if open == .leftovers {
                    if r.leftovers.isEmpty { empty("Nessun residuo evidente.") } else {
                        empty("Scegli solo quelli di app che ricordi di aver tolto. Nel dubbio, lasciali.")
                    }
                    ForEach(r.leftovers) { item in
                        HStack { SelectBox(url: item.url); SizedItemRow(item: item) }.padding(.leading, 34)
                    }
                }
                Divider()

                header(.others, "Da sapere: registri, backup di iPhone, Cestino", "info.circle", "")
                if open == .others { others(r).padding(.leading, 34) }
            }
        } else {
            NeedsScanView(item: .caches, title: "Trova i file temporanei", text: "Cerco cache, vecchi file di installazione e resti di app che hai tolto.")
        }
    }

    private func header(_ p: Part, _ title: String, _ icon: String, _ detail: String) -> some View {
        FoldHeader(title: title, icon: icon, tint: SidebarItem.caches.color, detail: detail, isOpen: open == p) { open = open == p ? nil : p }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).padding(.leading, 34).padding(.bottom, 8)
    }

    /// Solo da guardare: qui non si sceglie niente.
    private func others(_ r: ScanReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SizedItemRow(item: SizedItem(name: "Registri delle app (log)", url: Safety.home.appendingPathComponent("Library/Logs"), size: r.logsSize))
            HStack {
                Label("Cestino", systemImage: "trash")
                Spacer()
                Text(r.trashSize.map { Fmt.bytes($0) } ?? "serve «Accesso completo al disco»").foregroundStyle(r.trashSize == nil ? .secondary : .primary).monospacedDigit()
            }
            if !r.deviceBackupsReadable {
                Text("Backup di iPhone e iPad: per vederli serve «Accesso completo al disco».").foregroundStyle(.secondary)
            } else if r.deviceBackups.isEmpty {
                Text("Nessun backup di iPhone o iPad su questo Mac.").foregroundStyle(.secondary)
            } else {
                Text("Backup di iPhone e iPad. Sono importanti: si gestiscono dal Finder, scegliendo il dispositivo e poi «Gestisci backup».")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(r.deviceBackups) { SizedItemRow(item: $0) }
            }
        }
        .font(.callout)
        .padding(.bottom, 10)
    }
}
