import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// «Invia il tuo feedback» (2.5.0): l'insetto in alto a destra, come in MB21 e Zona Tracker.
/// Ogni feedback è un file a sé in ~/PuliziaMac/organizza/feedback (più lo screenshot, se c'è): resta sul Mac.
/// Quando Ignazio dice «controlla i feedback», Claude legge la cartella e sposta quelli sistemati in «fatti».
struct FeedbackNote: Codable, Equatable {
    enum Reason: String, Codable, CaseIterable, Identifiable {
        case nonFunziona = "Non funziona", nonCapisco = "Non capisco", idea = "Un'idea"
        var id: String { rawValue }
    }
    var data: Date
    var motivo: Reason
    var testo: String
    /// La sezione aperta in quel momento.
    var sezione: String
    var versione: String
    var macOS: String
    /// Nome del file dello screenshot, accanto a questo.
    var screenshot: String?
}

enum FeedbackStore {
    static let maxSide = 1600
    static var folder: URL { ChatHandoff.folder.appendingPathComponent("feedback", isDirectory: true) }

    /// Scrive il feedback. Prima lo screenshot, poi il testo: chi legge non trova mai un nome senza file.
    @discardableResult
    static func save(_ note: FeedbackNote, image: Data?, in folder: URL = FeedbackStore.folder) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = "feedback-" + f.string(from: note.data)
        var stem = base, n = 2
        while fm.fileExists(atPath: folder.appendingPathComponent(stem + ".json").path) { stem = "\(base)-\(n)"; n += 1 }

        var note = note
        note.screenshot = nil
        if let image {
            let name = stem + ".jpg"
            try image.write(to: folder.appendingPathComponent(name), options: .atomic)
            note.screenshot = name
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .iso8601
        let url = folder.appendingPathComponent(stem + ".json")
        try enc.encode(note).write(to: url, options: .atomic)
        return url
    }

    /// Lo screenshot ridotto (lato lungo al massimo `maxSide`) in JPEG; nil se non è un'immagine.
    static func reduced(_ data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// L'immagine negli appunti: uno screenshot copiato oppure il file di un'immagine copiato dal Finder.
    static func pasted(_ board: NSPasteboard = .general) -> Data? {
        // Prima il file: copiando dal Finder, negli appunti c'è anche la sua icona.
        if let url = NSURL(from: board) as URL?, url.isFileURL {
            return (try? Data(contentsOf: url)).flatMap(reduced)
        }
        return (board.data(forType: .png) ?? board.data(forType: .tiff)).flatMap(reduced)
    }
}

struct FeedbackSheet: View {
    let section: String
    let onClose: () -> Void
    @State private var reason: FeedbackNote.Reason?
    @State private var text: String
    @State private var image: Data?
    @State private var problem: String?
    @State private var sent = false

    init(section: String, reason: FeedbackNote.Reason? = nil, text: String = "", onClose: @escaping () -> Void) {
        self.section = section
        self.onClose = onClose
        _reason = State(initialValue: reason)
        _text = State(initialValue: text)
    }

    var body: some View {
        Group {
            if sent { thanks } else { form }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var thanks: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 38)).foregroundStyle(.green)
            Text("Feedback salvato").font(.headline)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            onClose()
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Invia il tuo feedback", systemImage: "ladybug").font(.title3.bold())
            Picker("Motivo", selection: $reason) {
                ForEach(FeedbackNote.Reason.allCases) { Text($0.rawValue).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Scrivi qui, anche due parole").foregroundStyle(.tertiary)
                            .padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                    }
                }
            attachment
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            Text("Dove sei: \(section) · versione \(AppInfo.version)").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Annulla", action: onClose).keyboardShortcut(.cancelAction)
                Button("Invia", action: send)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(reason == nil)
            }
        }
    }

    @ViewBuilder
    private var attachment: some View {
        if let image, let picture = NSImage(data: image) {
            HStack(spacing: 10) {
                Image(nsImage: picture).resizable().scaledToFit().frame(maxWidth: 150, maxHeight: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Button("Togli") { self.image = nil }
            }
        } else {
            HStack {
                Button("Allega uno screenshot…", action: choose)
                Button("Incolla") { use(FeedbackStore.pasted(), else: "Negli appunti non c'è un'immagine.") }
            }
        }
    }

    private func use(_ data: Data?, else message: String) {
        if let data { image = data; problem = nil } else { problem = message }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Allega"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use((try? Data(contentsOf: url)).flatMap(FeedbackStore.reduced), else: "Non riesco a leggere questa immagine.")
    }

    private func send() {
        guard let reason else { return }
        let note = FeedbackNote(data: Date(), motivo: reason, testo: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                sezione: section, versione: AppInfo.version,
                                macOS: ProcessInfo.processInfo.operatingSystemVersionString)
        do {
            try FeedbackStore.save(note, image: image)
            sent = true
        } catch {
            problem = "Non sono riuscito a salvarlo: \(error.localizedDescription)"
        }
    }
}

extension SelfTest {
    /// Due feedback nello stesso secondo, uno con screenshot: due file distinti, riletti uguali.
    static func feedbackTest() {
        func fail(_ m: String) -> Never { print("ERRORE feedback: \(m)"); exit(1) }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("feedback-" + UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        guard let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 1000, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                .representation(using: .png, properties: [:]),
              let small = FeedbackStore.reduced(big), let rep = NSBitmapImageRep(data: small) else { fail("screenshot non ridotto") }
        guard rep.pixelsWide == FeedbackStore.maxSide else { fail("screenshot largo \(rep.pixelsWide)") }
        guard FeedbackStore.reduced(Data("testo".utf8)) == nil else { fail("un testo è passato per immagine") }

        var note = FeedbackNote(data: Date(timeIntervalSince1970: 1_800_000_000), motivo: .idea, testo: "Più «compatto»\ne veloce",
                                sezione: "Mail", versione: "2.5.0 (53)", macOS: "27")
        do {
            let a = try FeedbackStore.save(note, image: small, in: dir)
            let b = try FeedbackStore.save(note, image: nil, in: dir)
            guard a != b else { fail("il secondo ha coperto il primo") }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            guard try dec.decode(FeedbackNote.self, from: Data(contentsOf: b)) == note else { fail("riletto diverso") }
            note.screenshot = a.deletingPathExtension().lastPathComponent + ".jpg"
            guard try dec.decode(FeedbackNote.self, from: Data(contentsOf: a)) == note,
                  fm.fileExists(atPath: dir.appendingPathComponent(note.screenshot!).path) else { fail("screenshot non collegato") }
        } catch { fail("\(error)") }
        print("Feedback ok")
    }
}
