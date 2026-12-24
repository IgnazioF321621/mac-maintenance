import SwiftUI
import AppKit

// MARK: Pannello «Cartelle di arrivo» (a destra dell'anteprima)

/// Le cartelle in cui possono finire i file: quelle che hai già, quelle della proposta e quelle nuove.
/// Ogni sottocartella accetta i file trascinati; con dei file selezionati, un clic ce li manda.
struct DestinationPanel: View {
    @ObservedObject var org: OrganizerModel
    var onNewRule: () -> Void
    /// Cartelle principali aperte o chiuse a mano (rispetto alla scelta automatica).
    @State private var flipped = Set<String>()
    @State private var target: String?
    @State private var newMiniFor: String?
    @State private var newMiniText = ""
    @State private var addingMacro = false
    @State private var newMacro = ""
    @State private var newMacroMini = ""
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Cartelle di arrivo", systemImage: "tray.and.arrow.down.fill").font(.headline)
                Text("In \(org.destName). Trascina qui i file, oppure selezionali e clicca una cartella.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Cerca", text: $search).textFieldStyle(.roundedBorder).controlSize(.small)
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(topics) { t in
                        macroRow(t.macro)
                        if isOpen(t.macro) {
                            ForEach(t.minis, id: \.self) { mini in miniRow(t.macro, mini) }
                            newMiniRow(t.macro)
                        }
                    }
                }
                .padding(8)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if addingMacro {
                    TextField("Cartella principale (es. \(NamingPrefs.shared.plan == nil ? "8. TECNOLOGIA" : "Hobby"))", text: $newMacro).textFieldStyle(.roundedBorder)
                    TextField("Sottocartella (es. Manuali)", text: $newMacroMini).textFieldStyle(.roundedBorder)
                        .onSubmit(addMacro)
                    HStack {
                        Button("Annulla") { addingMacro = false; newMacro = ""; newMacroMini = "" }
                        Spacer()
                        Button("Crea", action: addMacro).buttonStyle(.borderedProminent)
                            .disabled(newMacro.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .controlSize(.small)
                } else {
                    Button { addingMacro = true } label: { Label("Nuova cartella principale", systemImage: "folder.badge.plus") }
                        .buttonStyle(.link)
                    Button(action: onNewRule) { Label("Nuova regola", systemImage: "list.bullet.rectangle") }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
            .padding(12)
        }
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
    }

    private var topics: [OrganizerModel.TopicNode] {
        let all = org.allTopics
        let q = OrgRules.fold(search)
        guard !q.isEmpty else { return all }
        return all.compactMap { t -> OrganizerModel.TopicNode? in
            if OrgRules.fold(t.macro).contains(q) { return t }
            let m = t.minis.filter { OrgRules.fold($0).contains(q) }
            return m.isEmpty ? nil : OrganizerModel.TopicNode(macro: t.macro, minis: m)
        }
    }

    /// Aperte di solito: quelle con dei file, o tutte durante una ricerca.
    private func isOpen(_ macro: String) -> Bool {
        let auto = !search.isEmpty || org.count(macro: macro, mini: nil) > 0
        return flipped.contains(macro) ? !auto : auto
    }

    private func macroRow(_ macro: String) -> some View {
        let n = org.count(macro: macro, mini: nil)
        let key = macro + "\u{1}"
        return Button {
            if flipped.contains(macro) { flipped.remove(macro) } else { flipped.insert(macro) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOpen(macro) ? "chevron.down" : "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
                    .frame(width: 10)
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text(macro).font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if n > 0 { countBadge(n) }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(target == key ? Color.accentColor.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        // Rilasciando sulla cartella principale la si apre: i file vanno nelle sottocartelle.
        .dropDestination(for: String.self) { _, _ in
            flipped.insert(macro)
            return false
        } isTargeted: { on in
            if on { target = key } else if target == key { target = nil }
        }
    }

    private func miniRow(_ macro: String, _ mini: String) -> some View {
        let n = org.count(macro: macro, mini: mini)
        let key = macro + "\u{1}" + mini
        let isNew = org.extraTopics[macro]?.contains(mini) == true && !(org.diskTopics[macro]?.contains(mini) ?? false)
        return HStack(spacing: 6) {
            Image(systemName: target == key ? "folder.fill.badge.plus" : "folder")
                .foregroundStyle(target == key ? Color.accentColor : .secondary)
            Text(mini).font(.callout).lineLimit(1).truncationMode(.middle)
            if isNew { Text("nuova").font(.caption2.bold()).foregroundStyle(.green) }
            Spacer(minLength: 4)
            if n > 0 { countBadge(n) }
        }
        .padding(.vertical, 4).padding(.leading, 30).padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(target == key ? Color.accentColor.opacity(0.22) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(target == key ? Color.accentColor : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !org.selection.isEmpty else { return }
            org.assign(ids: Array(org.selection), macro: macro, mini: mini)
        }
        .help(org.selection.isEmpty ? "Trascina qui i file" : "Clic: sposta qui i \(org.selection.count) file selezionati")
        .dropDestination(for: String.self) { items, _ in
            org.drop(items, macro: macro, mini: mini)
        } isTargeted: { on in
            if on { target = key } else if target == key { target = nil }
        }
    }

    @ViewBuilder
    private func newMiniRow(_ macro: String) -> some View {
        if newMiniFor == macro {
            HStack(spacing: 4) {
                TextField("Nome sottocartella", text: $newMiniText)
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .onSubmit { addMini(macro) }
                Button { addMini(macro) } label: { Image(systemName: "checkmark.circle.fill") }
                    .buttonStyle(.borderless)
                Button { newMiniFor = nil; newMiniText = "" } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
            }
            .padding(.leading, 30).padding(.vertical, 2)
        } else {
            Button {
                newMiniFor = macro
                newMiniText = ""
            } label: {
                Label("Sottocartella", systemImage: "plus").font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .padding(.leading, 30).padding(.vertical, 2)
        }
    }

    private func addMini(_ macro: String) {
        let t = newMiniText.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        org.addTopic(macro: macro, mini: t)
        // Con dei file selezionati, ci vanno subito.
        if !org.selection.isEmpty { org.assign(ids: Array(org.selection), macro: macro, mini: t) }
        newMiniFor = nil
        newMiniText = ""
    }

    private func addMacro() {
        let m = newMacro.trimmingCharacters(in: .whitespaces)
        guard !m.isEmpty else { return }
        let n = newMacroMini.trimmingCharacters(in: .whitespaces)
        org.addTopic(macro: m, mini: n.isEmpty ? "Vari" : n)
        flipped.insert(Organizer.cleanTopic(m, fallback: "Da smistare"))
        addingMacro = false
        newMacro = ""
        newMacroMini = ""
    }

    private func countBadge(_ n: Int) -> some View {
        Text("\(n)").font(.caption2.bold()).monospacedDigit()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
    }
}

// MARK: Scelta della cartella (foglio)

struct DestinationPicker: View {
    @ObservedObject var org: OrganizerModel
    let title: String
    let onPick: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var newMiniFor: String?
    @State private var newMiniText = ""
    @State private var newMacro = ""
    @State private var newMacroMini = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).lineLimit(2)
            Text("Scegli una sottocartella in \(org.destName), oppure creane una nuova (nasce quando sposti i file).")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Cerca una cartella", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(topics) { t in
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                            Text(t.macro).font(.headline)
                        }
                        .padding(.top, 8)
                        ForEach(t.minis, id: \.self) { mini in
                            Button {
                                choose(t.macro, mini)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text(mini)
                                    Spacer()
                                    let n = org.count(macro: t.macro, mini: mini)
                                    if n > 0 { Text("\(n) file").font(.caption).foregroundStyle(.secondary) }
                                }
                                .padding(.vertical, 4).padding(.leading, 22).padding(.trailing, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PickRowStyle())
                        }
                        if newMiniFor == t.macro {
                            HStack {
                                TextField("Nome della sottocartella", text: $newMiniText)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { createMini(t.macro) }
                                Button("Crea e sposta") { createMini(t.macro) }
                                    .disabled(newMiniText.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            .padding(.leading, 22)
                        } else {
                            Button("+ Nuova sottocartella in «\(t.macro)»") { newMiniFor = t.macro; newMiniText = "" }
                                .buttonStyle(.link).font(.caption).padding(.leading, 22).padding(.vertical, 2)
                        }
                    }
                }
                .padding(.trailing, 6)
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 6) {
                Text("Nuova cartella principale:").font(.callout)
                TextField("es. \(NamingPrefs.shared.plan == nil ? "8. TECNOLOGIA" : "Hobby")", text: $newMacro).textFieldStyle(.roundedBorder)
                Text("›")
                TextField("sottocartella", text: $newMacroMini).textFieldStyle(.roundedBorder)
                Button("Crea e sposta") {
                    let n = newMacroMini.trimmingCharacters(in: .whitespaces)
                    org.addTopic(macro: newMacro, mini: n.isEmpty ? "Vari" : n)
                    choose(newMacro, n.isEmpty ? "Vari" : n)
                }
                .disabled(newMacro.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                Text("Le tue cartelle numerate hanno la precedenza: crea una principale nuova solo se serve davvero.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 560, height: 580)
    }

    private var topics: [OrganizerModel.TopicNode] {
        let all = org.allTopics
        let q = OrgRules.fold(search)
        guard !q.isEmpty else { return all }
        return all.compactMap { t -> OrganizerModel.TopicNode? in
            if OrgRules.fold(t.macro).contains(q) { return t }
            let m = t.minis.filter { OrgRules.fold($0).contains(q) }
            return m.isEmpty ? nil : OrganizerModel.TopicNode(macro: t.macro, minis: m)
        }
    }

    private func createMini(_ macro: String) {
        let t = newMiniText.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        org.addTopic(macro: macro, mini: t)
        choose(macro, t)
    }

    private func choose(_ macro: String, _ mini: String) {
        onPick(macro, mini)
        dismiss()
    }
}

/// Riga cliccabile che si illumina al passaggio del mouse.
struct PickRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PickRow(configuration: configuration)
    }
    private struct PickRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.accentColor.opacity(0.3) : (hover ? Color.accentColor.opacity(0.12) : .clear)))
                .onHover { hover = $0 }
        }
    }
}

// MARK: Regola (foglio)

struct RuleEditor: View {
    @ObservedObject var org: OrganizerModel
    @State var rule: OrgRule
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    static let kinds = ["Documenti", "Fogli di calcolo", "Presentazioni", "Immagini", "Video", "Audio", "Archivi",
                        "Installer", "Codice", "Email e contatti", "Font", "Altro"]

    var body: some View {
        let matches = org.matching(rule)
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "Nuova regola" : "Modifica la regola").font(.title3.bold())
            Text("Quando il nome di un file contiene queste parole, il file va sempre nella cartella che scegli. Le regole valgono per l'archivio Documenti e vincono sulla proposta automatica\(NamingPrefs.shared.usesClaude ? " e su quella di Claude" : "").")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Il nome contiene").gridColumnAlignment(.trailing)
                    TextField("es. Enegan (più parole: separale con la virgola)", text: $rule.contiene)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Tipo di file")
                    Picker("", selection: $rule.tipo) {
                        Text("Qualsiasi").tag("")
                        ForEach(Self.kinds, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                GridRow {
                    Text("Va in")
                    HStack(spacing: 6) {
                        TextField("Cartella principale", text: $rule.macro).textFieldStyle(.roundedBorder)
                        Text("›")
                        TextField("Sottocartella", text: $rule.mini).textFieldStyle(.roundedBorder)
                        Menu("Scegli") {
                            ForEach(org.allTopics) { t in
                                Menu(t.macro) {
                                    ForEach(t.minis, id: \.self) { mini in
                                        Button(mini) { rule.macro = t.macro; rule.mini = mini }
                                    }
                                }
                            }
                        }
                        .fixedSize()
                        .disabled(org.allTopics.isEmpty)
                    }
                }
                GridRow {
                    Text("Nome nuovo")
                    HStack(spacing: 6) {
                        TextField("Ente (es. Enegan)", text: $rule.ente).textFieldStyle(.roundedBorder)
                        TextField("Descrizione (es. Luce)", text: $rule.descrizione).textFieldStyle(.roundedBorder)
                    }
                }
            }
            Text("Il nome nuovo è facoltativo: si usa quando è accesa «Proponi anche il nome nuovo».")
                .font(.caption).foregroundStyle(.secondary)

            Divider()
            Group {
                if org.files.isEmpty {
                    Text("Anteprima: prepara la proposta in Organizza per vedere a quali file si applica.")
                } else if rule.terms.isEmpty {
                    Text("Anteprima: scrivi una parola per vedere quali file la rispettano.")
                } else if matches.isEmpty {
                    Text("Anteprima: per ora nessun file dell'elenco rispetta questa regola.")
                } else {
                    Text("Anteprima: vale per \(matches.count) file dell'elenco.")
                }
            }
            .font(.callout.bold())
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(matches.prefix(300)) { f in
                        HStack(spacing: 6) {
                            FileIcon(url: f.url)
                            Text(f.display).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("ora: \(f.place)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))

            HStack {
                if !isNew {
                    Button("Elimina", role: .destructive) { org.deleteRule(rule.id); dismiss() }
                }
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salva la regola") {
                    var r = rule
                    r.contiene = r.contiene.trimmingCharacters(in: .whitespaces)
                    r.macro = Organizer.cleanTopic(r.macro, fallback: "Da smistare")
                    r.mini = r.mini.trimmingCharacters(in: .whitespaces).isEmpty ? "" : Organizer.cleanTopic(r.mini, fallback: "Vari")
                    r.ente = Renamer.clean(r.ente)
                    r.descrizione = Renamer.clean(r.descrizione)
                    org.upsert(r)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(rule.terms.isEmpty || rule.macro.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 620, height: 600)
    }
}

// MARK: Passi guidati (Organizza 1.3)

/// Il numero tondo di un passo: verde con la spunta quando è fatto.
struct StepBadge: View {
    let n: Int
    var done = false
    var active = true
    var body: some View {
        ZStack {
            Circle().fill(done ? Color.green : (active ? Color.accentColor : Color.secondary.opacity(0.35)))
                .frame(width: 26, height: 26)
            if done {
                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
            } else {
                Text("\(n)").font(.callout.bold()).foregroundStyle(.white)
            }
        }
    }
}

/// Un riquadro per ogni passo: numero, titolo e quello che serve per farlo.
struct StepCard<Content: View>: View {
    let n: Int
    let title: String
    let note: String?
    let done: Bool
    let active: Bool
    let content: Content

    init(n: Int, title: String, note: String? = nil, done: Bool = false, active: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.n = n; self.title = title; self.note = note; self.done = done; self.active = active
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StepBadge(n: n, done: done, active: active)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(title).font(.headline).foregroundStyle(active || done ? .primary : .secondary)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.top, 3)
                if active || done { content }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(active && !done ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08)))
    }
}

/// La frase da scrivere a Claude in chat, con il pulsante «Copia».
struct ChatPhrase: View {
    let text: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.fill").foregroundStyle(Color.accentColor)
            Text("«\(text)»").font(.callout.italic()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            } label: {
                Label(copied ? "Copiata" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
    }
}
