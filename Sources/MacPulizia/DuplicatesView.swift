import SwiftUI

/// Doppioni: prima quanto si recupera e un solo pulsante; i gruppi uno per uno si aprono solo se servono.
struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @State private var shown = 50
    @State private var expanded: Set<UUID> = []
    @State private var kinds: Set<FileKind> = []
    /// Vero quando si sceglie gruppo per gruppo.
    @State private var listing: Bool

    init(listing: Bool = false) { _listing = State(initialValue: listing) }

    var body: some View {
        if model.folderScanning {
            FolderScanProgress(item: .duplicates)
        } else if let fs = model.folderScan {
            content(fs.duplicates, scope: fs)
        } else if let r = model.report {
            content(r.duplicates, scope: nil)
        } else {
            NeedsScanView(item: .duplicates, title: "Trova i doppioni", text: "Cerco i file che hai due o più volte. Poi decidi tu quali copie togliere.",
                          message: model.folderMessage)
        }
    }

    private func content(_ all: [DuplicateGroup], scope: FolderScan?) -> some View {
        let shownGroups = listing ? groups(all) : []
        let reclaimable = all.reduce(Int64(0)) { $0 + $1.reclaimable }
        let item = SidebarItem.duplicates
        return LazyList {
            if all.isEmpty {
                StepColumn {
                    StepHero(.done, .green, "Nessun doppione", scope == nil ? "Non hai file uguali da 512 KB in su." : "Non ci sono file uguali in queste cartelle.")
                    if let scope { FolderScanBar(scan: scope) } else { DropTip(item: item) }
                }
            } else if !listing {
                StepColumn {
                    StepHero(.icon(item.icon), item.color, "\(Fmt.bytes(reclaimable)) di copie in più",
                             "\(Fmt.count(all.count, "file è", "file sono")) sul Mac più di una volta. Di ognuno tengo la copia già sistemata.") {
                        BigButton("Controlla e togli le copie") {
                            all.forEach { model.selectCopies(of: $0) }
                            model.openReview()
                        }
                        Text("Prima vedi l'elenco. Vanno nel Cestino solo dopo il tuo sì.").font(.caption).foregroundStyle(.secondary)
                        Button("Preferisco scegliere io, uno per uno") { Motion.run { listing = true } }.buttonStyle(.link)
                    }
                    if let scope { FolderScanBar(scan: scope) } else { DropTip(item: item) }
                    if let m = model.folderMessage { InfoBox(icon: "info.circle", text: m, tint: .orange) }
                    HowItWorks(text: "Due file sono doppioni solo se hanno lo stesso identico contenuto: non basta lo stesso nome. Tengo la copia già sistemata (nelle cartelle numerate, con il nome «[Ente] …»), non quella rimasta in Download, Scrivania, INBOX o «Da smistare»; a parità, la più vecchia. In ogni gruppo resta sempre almeno una copia. La libreria Foto non viene toccata: per quella c'è la sezione Foto.")
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    StepTitle(item, "\(Fmt.bytes(reclaimable)) in \(Fmt.count(all.count, "gruppo", "gruppi"))", "Spunta le copie da togliere. Una per gruppo resta sempre.") {
                        Button("Indietro") { Motion.run { listing = false } }
                    }
                    HStack {
                        Button("Scegli tutte le copie") { all.forEach { model.selectCopies(of: $0) } }
                            .help("In ogni gruppo tiene quella «Da tenere»")
                        Button("Nessuna") { model.deselect(all.flatMap { $0.files.map { $0.url } }) }
                    }
                    .controlSize(.small)
                    KindFilterBar(chosen: $kinds, urls: all.compactMap { $0.files.first?.url },
                                  visible: shownGroups.flatMap { $0.files.map(\.url) })
                }
                ForEach(shownGroups.prefix(shown)) { group in
                    DuplicateGroupView(group: group, isExpanded: expanded.contains(group.id)) {
                        expanded.insert(group.id)
                    }
                }
                if shownGroups.count > shown {
                    Button("Mostra altri 50 gruppi") { shown += 50 }.padding(.top, 12)
                }
            }
        }
    }

    /// I gruppi del tipo scelto (in un gruppo i file sono identici, quindi basta guardare il primo).
    private func groups(_ all: [DuplicateGroup]) -> [DuplicateGroup] {
        kinds.isEmpty ? all : all.filter { g in g.files.first.map { FileKind.matches($0.url, kinds) } ?? false }
    }
}

struct DuplicateGroupView: View {
    @EnvironmentObject var model: AppModel
    let group: DuplicateGroup
    let isExpanded: Bool
    let expand: () -> Void
    static let previewCount = 8

    var body: some View {
        let files = isExpanded ? group.files : Array(group.files.prefix(Self.previewCount))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(group.files.count) copie da \(Fmt.bytes(group.size)) · si recuperano \(Fmt.bytes(group.reclaimable))")
                    .font(.headline)
                Spacer()
                CompareButton(urls: group.files.map(\.url))
                Button("Seleziona le copie") { model.selectCopies(of: group) }
                    .controlSize(.small)
            }
            .padding(.top, 18)
            .padding(.bottom, 4)
            ForEach(files) { file in
                HStack {
                    SelectBox(url: file.url, enabled: model.canSelect(file.url, in: group))
                    FileRow(file: file, badge: file.url == group.suggestedKeep ? "Da tenere" : nil)
                }
                RowDivider()
            }
            if !isExpanded && group.files.count > Self.previewCount {
                Button("Mostra tutte le \(group.files.count) copie") { expand() }
                    .buttonStyle(.link)
                    .padding(.top, 4)
            }
        }
    }
}
