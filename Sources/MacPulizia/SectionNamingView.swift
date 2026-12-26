import SwiftUI

/// Il formato dei nomi di una sezione, sempre visibile, con «Cambia».
struct SectionNameBar: View {
    let section: NamingSection
    /// I file tengono il nome che hanno.
    let keepsNames: Bool
    let busy: Bool
    /// Sta ricavando i nomi nuovi.
    var preparing = false
    /// Da fare prima di aprire la scelta (salvare le altre impostazioni).
    var before: () -> Void = {}
    @ObservedObject private var center = NamingCenter.shared

    var body: some View {
        let n = NamingPrefs.shared.names(section)
        HStack(spacing: 10) {
            Image(systemName: "character.cursor.ibeam").foregroundStyle(Color.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(keepsNames ? "I file tengono il loro nome" : "Nomi dei file: «\(n.file.example)»").font(.callout)
                if section.hasFolders {
                    Text("Nomi delle cartelle: \(n.cartelle == .invariato ? "come sono" : "«\(n.cartelle.example)»")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if preparing {
                ProgressView().controlSize(.small)
                Text("Preparo i nomi…").font(.caption).foregroundStyle(.secondary)
            }
            Button("Cambia") { before(); center.show(section) }
                .disabled(busy)
                .help("Scegli il formato dei nomi per la sezione \(section.title)")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.purple.opacity(0.08)))
    }
}

/// Il nome che prenderà il file, sotto quello di adesso.
struct NewNameLine: View {
    let name: String
    var body: some View {
        Label(name, systemImage: "arrow.turn.down.right")
            .font(.callout).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
    }
}

extension View {
    /// La prima volta che si apre la sezione chiede il formato dei nomi. Con un lavoro in corso, la volta dopo.
    func asksNames(_ section: NamingSection, busy: Bool) -> some View {
        onAppear {
            guard !busy, !NamingPrefs.shared.asked(section) else { return }
            DispatchQueue.main.async { NamingCenter.shared.show(section) }
        }
    }
}

/// «Che nome do ai file?» per una sola sezione.
@MainActor
struct SectionNamesView: View {
    let model: AppModel
    let section: NamingSection
    let onClose: () -> Void
    private let firstTime: Bool
    private let before: SectionNames
    @State private var names: SectionNames

    init(model: AppModel, section: NamingSection, onClose: @escaping () -> Void) {
        self.model = model
        self.section = section
        self.onClose = onClose
        firstTime = !NamingPrefs.shared.asked(section)
        var n = NamingPrefs.shared.names(section)
        if section == .organize { n.originale = !model.organizer.alsoRename }
        before = n
        _names = State(initialValue: n)
    }

    private var working: Bool {
        switch section {
        case .rename: return model.renamer.busy
        case .organize: return model.organizer.busy
        case .convert: return model.converter.busy
        case .compress: return model.compressor.busy
        }
    }
    /// In Organizza le cartelle proposte si rifanno da capo.
    private var restarts: Bool {
        section == .organize && names.cartelle != before.cartelle && !model.organizer.files.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(section.title): come vuoi i nomi?").font(.title2.bold())
                Text(firstTime ? "Te lo chiedo solo la prima volta. Il formato resta scritto in alto nella sezione, con «Cambia» accanto."
                               : "Vale solo per la sezione \(section.title), dai prossimi nomi in poi.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if section.canKeepNames { keepPicker }
                    if !names.originale || !section.canKeepNames { NameStyleEditor(style: $names.file) }
                    if section.hasFolders { folderPicker }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            Divider()
            HStack {
                Button(firstTime ? "Più tardi" : "Annulla", action: onClose).keyboardShortcut(.cancelAction)
                Spacer()
                if working {
                    Text("Aspetta la fine del lavoro in corso.").font(.caption).foregroundStyle(.secondary)
                } else if restarts {
                    Text("La proposta già pronta si rifà da capo.").font(.caption).foregroundStyle(.orange)
                }
                Button(firstTime ? "Usa questo formato" : "Salva", action: save)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .padding(20)
        .frame(width: 680, height: 620)
    }

    private var keepPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Nome del file", selection: $names.originale) {
                Text("Quello che ha già").tag(true)
                Text("Il tuo formato").tag(false)
            }
            .pickerStyle(.segmented).fixedSize()
            if names.originale {
                Text(section == .organize ? "I file cambiano solo cartella."
                                          : "Il file nuovo si chiama come l'originale, per esempio «scan0003» resta «scan0003».")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nomi delle cartelle").font(.headline)
            Picker("Nomi delle cartelle", selection: $names.cartelle) {
                ForEach(FolderStyle.allCases) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            Text("Verranno così: \(names.cartelle.example)").font(.callout.monospaced())
            Text(section == .organize ? "Vale per le cartelle nuove: quelle che hai già tengono il loro nome."
                                      : "Le cartelle numerate, come «3. BUSINESS», restano come sono.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func save() {
        let foldersChanged = names.cartelle != before.cartelle
        var stored = names
        if section.hasFolders { stored.originale = false }   // in Organizza lo dice «Proponi anche il nome nuovo»
        NamingPrefs.shared.save(stored, for: section)
        switch section {
        case .rename:
            model.renamer.style = names.file
            if foldersChanged { model.renamer.refreshFolders() }
        case .organize:
            let org = model.organizer
            if foldersChanged && !org.files.isEmpty { org.reset() }
            if org.alsoRename == names.originale { org.alsoRename = !names.originale } else { org.refreshNames() }
        case .convert: model.converter.names.refresh()
        case .compress: model.compressor.names.refresh()
        }
        NamingCenter.shared.changed()
        onClose()
    }
}
