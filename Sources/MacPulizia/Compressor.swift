import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Darwin

// MARK: - Tipi

enum CompKind: String, CaseIterable, Codable {
    case video = "Video"
    case photo = "Foto JPEG"
    case image = "Immagini non compresse"
    case audio = "Audio non compresso"

    /// Vero = il risultato è identico all'originale (controllato bit per bit).
    var lossless: Bool { self == .image || self == .audio }
    var modeLabel: String { lossless ? "Senza perdita" : "Perdita invisibile" }

    var title: String {
        switch self {
        case .video: return "Video → HEVC (H.265)"
        case .photo: return "Foto JPEG → HEIC"
        case .image: return "Immagini TIFF e BMP → compresse"
        case .audio: return "Audio WAV e AIFF → Apple Lossless"
        }
    }

    var icon: String {
        switch self {
        case .video: return "film"
        case .photo: return "photo"
        case .image: return "photo.artframe"
        case .audio: return "waveform"
        }
    }

    var explanation: String {
        switch self {
        case .video:
            return "Il video viene ricodificato nel formato moderno HEVC, lo stesso che usa l'iPhone, con una qualità alta fissata in base alla risoluzione. A occhio non si vede differenza. Il nome del file non cambia."
        case .photo:
            return "La foto diventa HEIC, il formato delle foto dell'iPhone, con data, luogo e altri dati conservati. A occhio non si vede differenza. Attenzione: il file cambia estensione (.heic) e alcuni vecchi PC Windows o siti web potrebbero non aprirlo."
        case .image:
            return "Le immagini non compresse vengono compresse senza alcuna perdita: l'app controlla pixel per pixel che il risultato sia identico. I TIFF restano TIFF, i BMP diventano PNG."
        case .audio:
            return "L'audio non compresso diventa Apple Lossless (.m4a), che si apre con Musica e QuickTime. L'app controlla campione per campione che il suono sia identico all'originale."
        }
    }
}

struct CompCandidate: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let kind: CompKind
    let size: Int64
    let estimated: Int64
    let detail: String
    let modified: Date?
    /// Solo video: bit al secondo scelti per il video compresso.
    var targetBitrate: Double = 0

    var name: String { url.lastPathComponent }
    var folder: String { Fmt.shortPath(url.deletingLastPathComponent()) }
    var saving: Int64 { max(size - estimated, 0) }
}

struct CompSkipped: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int64
    let reason: String
    var name: String { url.lastPathComponent }
}

struct CompScanResult {
    var candidates: [CompCandidate] = []
    var skipped: [CompSkipped] = []
    var filesExamined = 0
    var cloudOnly = 0
}

struct CompError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - Ricerca (solo lettura)

/// Cerca i file che si possono comprimere. IMPORTANTE: legge soltanto.
enum CompressScanner {
    static let videoExt: Set<String> = ["mov", "mp4", "m4v"]
    static let jpegExt: Set<String> = ["jpg", "jpeg"]
    static let tiffExt: Set<String> = ["tif", "tiff"]
    static let bmpExt: Set<String> = ["bmp"]
    static let audioExt: Set<String> = ["wav", "wave", "aif", "aiff"]

    struct Limits {
        var video: Int64 = 20 * 1_024 * 1_024
        var photo: Int64 = 1 * 1_024 * 1_024
        var image: Int64 = 2 * 1_024 * 1_024
        var audio: Int64 = 5 * 1_024 * 1_024
        static let tiny = Limits(video: 1, photo: 1, image: 1, audio: 1)
    }

    struct RawFile {
        let url: URL
        let size: Int64
        let modified: Date?
        let ext: String
    }

    /// Cartella Inizio (senza Libreria) e iCloud Drive (solo file scaricati).
    static func defaultRoots() -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        let items = (try? fm.contentsOfDirectory(at: Safety.home, includingPropertiesForKeys: [.isDirectoryKey],
                                                  options: [.skipsHiddenFiles])) ?? []
        for item in items where item.lastPathComponent != "Library" {
            roots.append(item)
        }
        if fm.fileExists(atPath: Safety.iCloudDrive.path) { roots.append(Safety.iCloudDrive) }
        return roots
    }

    static func kind(forExtension ext: String) -> CompKind? {
        if videoExt.contains(ext) { return .video }
        if jpegExt.contains(ext) { return .photo }
        if tiffExt.contains(ext) || bmpExt.contains(ext) { return .image }
        if audioExt.contains(ext) { return .audio }
        return nil
    }

    /// Elenca i file interessanti (sincrono: gli enumeratori non si usano nel codice asincrono).
    static func collect(roots: [URL], limits: Limits, isCancelled: () -> Bool,
                        progress: (String) -> Void) -> (files: [RawFile], examined: Int, cloudOnly: Int) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
                                      .fileSizeKey, .contentModificationDateKey, .isUbiquitousItemKey,
                                      .ubiquitousItemDownloadingStatusKey]
        let keySet = Set(keys)
        var out: [RawFile] = []
        var examined = 0
        var cloudOnly = 0
        var seen = Set<String>()
        for root in roots {
            if isCancelled() { break }
            let v0 = try? root.resourceValues(forKeys: keySet)
            if v0?.isRegularFile == true {
                // File sparso direttamente nella cartella Inizio.
                consider(root, v0, limits: limits, into: &out, seen: &seen)
                examined += 1
                continue
            }
            if Safety.isProtected(root) || v0?.isPackage == true { continue }
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
                                         errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in en {
                if isCancelled() { break }
                let v = try? url.resourceValues(forKeys: keySet)
                if v?.isSymbolicLink == true { continue }
                let isDir = v?.isDirectory == true
                if Safety.isProtected(url) { if isDir { en.skipDescendants() }; continue }
                if Safety.isCloudOnly(url, values: v) {
                    cloudOnly += 1
                    if isDir { en.skipDescendants() }
                    continue
                }
                if isDir {
                    // App, librerie di iMovie/Final Cut, progetti: non si guarda dentro.
                    if v?.isPackage == true { en.skipDescendants() }
                    // L'iCloud Drive si analizza a parte (evita di contarlo due volte).
                    if url.path == Safety.iCloudDrive.path && root.path != url.path { en.skipDescendants() }
                    continue
                }
                guard v?.isRegularFile == true else { continue }
                examined += 1
                consider(url, v, limits: limits, into: &out, seen: &seen)
                if examined % 300 == 0 { progress("\(examined) file esaminati · \(url.lastPathComponent)") }
            }
        }
        return (out, examined, cloudOnly)
    }

    private static func consider(_ url: URL, _ v: URLResourceValues?, limits: Limits,
                                 into out: inout [RawFile], seen: inout Set<String>) {
        let ext = url.pathExtension.lowercased()
        guard let kind = kind(forExtension: ext) else { return }
        let size = Int64(v?.fileSize ?? 0)
        let min: Int64
        switch kind {
        case .video: min = limits.video
        case .photo: min = limits.photo
        case .image: min = limits.image
        case .audio: min = limits.audio
        }
        guard size >= min, !seen.contains(url.path) else { return }
        seen.insert(url.path)
        out.append(RawFile(url: url, size: size, modified: v?.contentModificationDate, ext: ext))
    }

    static func scan(roots: [URL], limits: Limits = Limits(), isCancelled: @escaping () -> Bool,
                     progress: @escaping (String) -> Void) async -> CompScanResult {
        let c = collect(roots: roots, limits: limits, isCancelled: isCancelled, progress: progress)
        var result = CompScanResult(filesExamined: c.examined, cloudOnly: c.cloudOnly)
        for (i, f) in c.files.enumerated() {
            if isCancelled() { break }
            if i % 5 == 0 { progress("Controllo \(i + 1) di \(c.files.count) · \(f.url.lastPathComponent)") }
            let r: Result<CompCandidate, CompError>
            switch kind(forExtension: f.ext) {
            case .video: r = await analyzeVideo(f)
            case .photo: r = analyzePhoto(f)
            case .image: r = analyzeImage(f)
            case .audio: r = analyzeAudio(f)
            case nil: continue
            }
            switch r {
            case .success(let cand): result.candidates.append(cand)
            case .failure(let e): result.skipped.append(CompSkipped(url: f.url, size: f.size, reason: e.message))
            }
        }
        result.candidates.sort { $0.saving > $1.saving }
        result.skipped.sort { $0.size > $1.size }
        return result
    }

    // MARK: Video

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff), UInt8((code >> 8) & 0xff), UInt8(code & 0xff)]
        return String(bytes: bytes, encoding: .ascii) ?? "?"
    }

    static func codecName(_ sub: String) -> String? {
        switch sub {
        case "avc1", "avc3": return "H.264"
        case "apcn", "apch", "apcs", "apco", "ap4h", "ap4x": return "ProRes"
        case "mp4v": return "MPEG-4"
        case "jpeg", "dmb1", "mjpa", "mjpb": return "Motion JPEG"
        case "dvc ", "dvcp", "dvpp", "dv5n", "dv5p", "dvh5", "dvh6": return "DV"
        default: return nil
        }
    }

    static func fileType(for ext: String) -> AVFileType {
        switch ext {
        case "mp4": return .mp4
        case "m4v": return .m4v
        default: return .mov
        }
    }

    static func analyzeVideo(_ f: RawFile) async -> Result<CompCandidate, CompError> {
        let asset = AVURLAsset(url: f.url)
        guard let (duration, tracks) = try? await asset.load(.duration, .tracks) else {
            return .failure(CompError("Il Mac non riesce a leggerlo"))
        }
        let videos = tracks.filter { $0.mediaType == .video }
        let audios = tracks.filter { $0.mediaType == .audio }
        let others = tracks.filter { ![AVMediaType.video, .audio, .timecode, .metadata].contains($0.mediaType) }
        guard videos.count == 1 else { return .failure(CompError(videos.isEmpty ? "Non contiene video" : "Ha più tracce video")) }
        guard audios.count <= 1 else { return .failure(CompError("Ha più tracce audio (es. più lingue): lo lascio com'è")) }
        guard others.isEmpty else { return .failure(CompError("Contiene sottotitoli o capitoli: lo lascio com'è")) }
        let vt = videos[0]
        guard let (descs, rate, size, fps) = try? await vt.load(.formatDescriptions, .estimatedDataRate, .naturalSize, .nominalFrameRate),
              let desc = descs.first else { return .failure(CompError("Il Mac non riesce a leggerlo")) }
        let sub = fourCC(CMFormatDescriptionGetMediaSubType(desc))
        if ["hvc1", "hev1", "dvh1", "dvhe"].contains(sub) { return .failure(CompError("È già in HEVC: non c'è nulla da guadagnare")) }
        if sub == "av01" { return .failure(CompError("È già in AV1, un formato efficiente")) }
        guard let codec = codecName(sub) else { return .failure(CompError("Formato video \(sub) non gestito")) }
        if let tf = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
           tf == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) || tf == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
            return .failure(CompError("Video HDR: lo lascio com'è per non perdere la luminosità"))
        }
        let secs = duration.seconds
        guard secs.isFinite, secs >= 1 else { return .failure(CompError("Troppo corto")) }
        let w = abs(size.width), h = abs(size.height)
        guard w >= 16, h >= 16 else { return .failure(CompError("Dimensioni non valide")) }
        let source = rate > 0 ? Double(rate) : Double(f.size) * 8 / secs
        let target = targetBitrate(source: source, width: w, height: h, fps: Double(fps))
        guard target <= source * 0.75 else {
            return .failure(CompError("È già compresso in modo efficiente: si risparmierebbe poco"))
        }
        var audioBits: Double = 0
        if let at = audios.first, let (aDescs, aRate) = try? await at.load(.formatDescriptions, .estimatedDataRate) {
            let aac = aDescs.first.map { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC } ?? false
            let channels = aDescs.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 2
            if aac || fileType(for: f.ext) == .mov {
                audioBits = Double(aRate)
            } else {
                guard channels <= 2 else { return .failure(CompError("Audio multicanale in MP4: lo lascio com'è")) }
                audioBits = 256_000
            }
        }
        let estimated = Int64((target + audioBits) * secs / 8 * 1.03)
        guard Double(estimated) < Double(f.size) * 0.85 else {
            return .failure(CompError("Si risparmierebbe meno del 15%"))
        }
        let minutes = secs >= 60 ? "\(Int(secs / 60)) min" : "\(Int(secs)) s"
        let detail = "\(codec) · \(Int(w))×\(Int(h)) · \(minutes) · \(String(format: "%.1f", source / 1_000_000)) → \(String(format: "%.1f", target / 1_000_000)) Mbit/s"
        return .success(CompCandidate(url: f.url, kind: .video, size: f.size, estimated: estimated, detail: detail,
                                      modified: f.modified, targetBitrate: target))
    }

    /// Qualità del video compresso: metà dei bit dell'originale, ma mai sotto una soglia
    /// generosa in base a risoluzione e fotogrammi (≈ 4,4 Mbit/s per 1080p a 30 fps).
    static func targetBitrate(source: Double, width: Double, height: Double, fps: Double) -> Double {
        let pixelsPerSecond = width * height * max(min(fps, 120), 24)
        let floor = pixelsPerSecond * 0.07
        return max(source * 0.5, floor)
    }

    // MARK: Immagini

    static func analyzePhoto(_ f: RawFile) -> Result<CompCandidate, CompError> {
        guard let src = CGImageSourceCreateWithURL(f.url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return .failure(CompError("Il Mac non riesce a leggerla")) }
        let bytesPerPixel = Double(f.size) / Double(w * h)
        guard bytesPerPixel >= 0.2 else { return .failure(CompError("È già molto compressa: si risparmierebbe poco")) }
        let estimated = Int64(Double(f.size) * 0.5)
        return .success(CompCandidate(url: f.url, kind: .photo, size: f.size, estimated: estimated,
                                      detail: "JPEG · \(w)×\(h)", modified: f.modified))
    }

    static func analyzeImage(_ f: RawFile) -> Result<CompCandidate, CompError> {
        guard let src = CGImageSourceCreateWithURL(f.url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return .failure(CompError("Il Mac non riesce a leggerla"))
        }
        let isBMP = bmpExt.contains(f.ext)
        if !isBMP {
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let compression = tiff?[kCGImagePropertyTIFFCompression] as? Int ?? 1
            guard compression == 1 else { return .failure(CompError("È già compressa")) }
        }
        guard w * h <= 60_000_000 else { return .failure(CompError("Troppo grande per il controllo pixel per pixel")) }
        guard let model = img.colorSpace?.model, model == .rgb || model == .monochrome else {
            return .failure(CompError("Colori per la stampa (CMYK): la lascio com'è"))
        }
        let pages = CGImageSourceGetCount(src)
        let estimated = Int64(Double(f.size) * (isBMP ? 0.5 : 0.6))
        let detail = (isBMP ? "BMP → PNG" : "TIFF non compresso") + " · \(w)×\(h)" + (pages > 1 ? " · \(pages) pagine" : "")
        return .success(CompCandidate(url: f.url, kind: .image, size: f.size, estimated: estimated,
                                      detail: detail, modified: f.modified))
    }

    // MARK: Audio

    static func analyzeAudio(_ f: RawFile) -> Result<CompCandidate, CompError> {
        guard let file = try? AVAudioFile(forReading: f.url) else { return .failure(CompError("Il Mac non riesce a leggerlo")) }
        let s = file.fileFormat.settings
        let isFloat = (s[AVLinearPCMIsFloatKey] as? Bool) ?? false
        let bits = (s[AVLinearPCMBitDepthKey] as? Int) ?? 0
        let formatID = (s[AVFormatIDKey] as? UInt32) ?? 0
        guard formatID == kAudioFormatLinearPCM else { return .failure(CompError("Non è audio non compresso")) }
        guard !isFloat, bits == 16 || bits == 24 else {
            return .failure(CompError("Audio a \(bits) bit\(isFloat ? " in virgola mobile" : ""): lo lascio com'è"))
        }
        let ch = file.fileFormat.channelCount
        guard ch >= 1, ch <= 2 else { return .failure(CompError("Audio multicanale: lo lascio com'è")) }
        let sr = file.fileFormat.sampleRate
        let secs = sr > 0 ? Double(file.length) / sr : 0
        let minutes = secs >= 60 ? "\(Int(secs / 60)) min" : "\(Int(secs)) s"
        let detail = "\(bits) bit · \(String(format: "%.1f", sr / 1000)) kHz · \(ch == 1 ? "mono" : "stereo") · \(minutes)"
        return .success(CompCandidate(url: f.url, kind: .audio, size: f.size, estimated: Int64(Double(f.size) * 0.55),
                                      detail: detail, modified: f.modified))
    }
}

// MARK: - Compressione

enum Compressor {
    private static let fm = FileManager.default

    /// Cartella di lavoro: qui nascono i file compressi prima del controllo.
    static var workDir: URL {
        Safety.home.appendingPathComponent("Library/Caches/Pulizia Mac/compressione", isDirectory: true)
    }

    static func outputExtension(_ c: CompCandidate) -> String {
        let ext = c.url.pathExtension.lowercased()
        switch c.kind {
        case .video: return c.url.pathExtension
        case .photo: return "heic"
        case .image: return CompressScanner.bmpExt.contains(ext) ? "png" : c.url.pathExtension
        case .audio: return "m4a"
        }
    }

    static func newWorkURL(ext: String, prefix: String = "") -> URL {
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        return workDir.appendingPathComponent(prefix + UUID().uuidString).appendingPathExtension(ext)
    }

    /// Svuota la cartella di lavoro (solo file creati dall'app).
    static func clearWorkDir() {
        try? fm.removeItem(at: workDir)
    }

    struct Outcome {
        var entry: LogEntry?
        var newSize: Int64 = 0
        var error: String?
    }

    /// Comprime un file: crea la versione nuova, la controlla, la mette al posto
    /// dell'originale e sposta l'originale nel Cestino (annotato nel registro).
    static func process(_ c: CompCandidate, operationID: UUID, isCancelled: @escaping () -> Bool,
                        progress: @escaping (Double) -> Void) async -> Outcome {
        if let why = Cleaner.refusalReason(for: c.url) { return Outcome(error: why) }
        let attrs = try? fm.attributesOfItem(atPath: c.url.path)
        guard let size = (attrs?[.size] as? NSNumber)?.int64Value, size == c.size else {
            return Outcome(error: "Il file è cambiato dopo la ricerca: rifai la ricerca")
        }
        if let mod = attrs?[.modificationDate] as? Date, Date().timeIntervalSince(mod) < 120 {
            return Outcome(error: "Modificato da pochissimo (forse è ancora in uso)")
        }
        if DiskInfo.current().available < c.estimated + 1_000_000_000 {
            return Outcome(error: "Spazio libero insufficiente per lavorare in sicurezza")
        }
        let tmp = newWorkURL(ext: outputExtension(c))
        defer { try? fm.removeItem(at: tmp) }
        do {
            try await encode(c, to: tmp, previewSeconds: nil, isCancelled: isCancelled, progress: progress)
            if let problem = await verify(c, output: tmp) {
                return Outcome(error: "Controllo non superato: \(problem). L'originale resta com'era.")
            }
        } catch is CancellationError {
            return Outcome(error: "Interrotto")
        } catch {
            return Outcome(error: "Compressione non riuscita: \(error.localizedDescription)")
        }
        let newAttrs = try? fm.attributesOfItem(atPath: tmp.path)
        let newSize = (newAttrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard newSize > 0, Double(newSize) < Double(size) * 0.9 else {
            return Outcome(newSize: newSize, error: "Il risparmio sarebbe troppo piccolo (\(Fmt.bytes(size)) → \(Fmt.bytes(newSize))): lasciato com'era")
        }
        copyAttributes(from: c.url, to: tmp, original: attrs ?? [:])

        let item = CleanupItem(url: c.url, size: size, category: .compressed,
                               reason: "Sostituito dalla versione compressa")
        let dir = c.url.deletingLastPathComponent()
        let base = c.url.deletingPathExtension().lastPathComponent
        let sameName = dir.appendingPathComponent(base).appendingPathExtension(outputExtension(c))
        var dest = sameName
        var entry: LogEntry

        if sameName.path == c.url.path {
            // Stesso nome: prima l'originale nel Cestino, poi la versione nuova al suo posto.
            let res = Cleaner.run([item], operationID: operationID, progress: { _, _ in })
            guard let e = res.moved.first else {
                return Outcome(error: res.failed.first?.reason ?? "Spostamento nel Cestino non riuscito")
            }
            entry = e
            do {
                try fm.moveItem(at: tmp, to: dest)
            } catch {
                _ = Cleaner.restore(e)
                return Outcome(error: "Non riesco a mettere la versione compressa al suo posto: \(error.localizedDescription). L'originale è stato rimesso dov'era.")
            }
        } else {
            // Nome diverso (es. .jpg → .heic): prima la versione nuova, poi l'originale nel Cestino.
            var n = 1
            while fm.fileExists(atPath: dest.path) {
                n += 1
                dest = dir.appendingPathComponent(n == 2 ? "\(base) (compresso)" : "\(base) (compresso \(n - 1))")
                    .appendingPathExtension(outputExtension(c))
            }
            do {
                try fm.moveItem(at: tmp, to: dest)
            } catch {
                return Outcome(error: "Non riesco a salvare la versione compressa: \(error.localizedDescription)")
            }
            let res = Cleaner.run([item], operationID: operationID, progress: { _, _ in })
            guard let e = res.moved.first else {
                try? fm.removeItem(at: dest)   // è il file appena creato dall'app
                return Outcome(error: res.failed.first?.reason ?? "Spostamento nel Cestino non riuscito")
            }
            entry = e
        }
        entry.replacementPath = dest.path
        entry.newSize = newSize
        return Outcome(entry: entry, newSize: newSize)
    }

    /// Date, etichette del Finder e altre informazioni dell'originale passano alla versione nuova.
    static func copyAttributes(from src: URL, to dst: URL, original: [FileAttributeKey: Any]) {
        _ = copyfile(src.path, dst.path, nil, copyfile_flags_t(COPYFILE_XATTR))
        var keep: [FileAttributeKey: Any] = [:]
        if let d = original[.creationDate] { keep[.creationDate] = d }
        if let d = original[.modificationDate] { keep[.modificationDate] = d }
        if let p = original[.posixPermissions] { keep[.posixPermissions] = p }
        try? fm.setAttributes(keep, ofItemAtPath: dst.path)
    }

    /// Anteprima: comprime una parte (video, primi 15 secondi) o tutta l'immagine in un file temporaneo.
    static func preview(_ c: CompCandidate) async throws -> URL {
        let out = newWorkURL(ext: outputExtension(c), prefix: "anteprima-")
        try await encode(c, to: out, previewSeconds: c.kind == .video ? 15 : nil, isCancelled: { false }, progress: { _ in })
        return out
    }

    static func encode(_ c: CompCandidate, to out: URL, previewSeconds: Double?, isCancelled: @escaping () -> Bool,
                       progress: @escaping (Double) -> Void) async throws {
        switch c.kind {
        case .video:
            try await encodeVideo(c, to: out, limit: previewSeconds, isCancelled: isCancelled, progress: progress)
        case .photo:
            try encodeImage(c.url, to: out, type: UTType.heic.identifier,
                            properties: [kCGImageDestinationLossyCompressionQuality: 0.8])
        case .image:
            if CompressScanner.bmpExt.contains(c.url.pathExtension.lowercased()) {
                try encodeImage(c.url, to: out, type: UTType.png.identifier, properties: [:])
            } else {
                try encodeImage(c.url, to: out, type: UTType.tiff.identifier,
                                properties: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]])
            }
        case .audio:
            try encodeALAC(c.url, to: out, isCancelled: isCancelled, progress: progress)
        }
    }

    // MARK: Video

    static func encodeVideo(_ c: CompCandidate, to out: URL, limit: Double?, isCancelled: @escaping () -> Bool,
                            progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: c.url)
        let (duration, tracks, metadata) = try await asset.load(.duration, .tracks, .metadata)
        guard let vt = tracks.first(where: { $0.mediaType == .video }) else { throw CompError("nessuna traccia video") }
        let at = tracks.first(where: { $0.mediaType == .audio })
        let (rate, size, fps, transform) = try await vt.load(.estimatedDataRate, .naturalSize, .nominalFrameRate, .preferredTransform)
        let secs = duration.seconds
        let total = limit.map { min($0, secs) } ?? secs
        let target = c.targetBitrate > 0 ? c.targetBitrate
            : CompressScanner.targetBitrate(source: rate > 0 ? Double(rate) : Double(c.size) * 8 / max(secs, 1),
                                            width: abs(size.width), height: abs(size.height), fps: Double(fps))

        let reader = try AVAssetReader(asset: asset)
        if limit != nil {
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: total, preferredTimescale: 600))
        }
        let vOut = AVAssetReaderTrackOutput(track: vt, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { throw CompError("video non leggibile") }
        reader.add(vOut)

        let fileType = CompressScanner.fileType(for: c.url.pathExtension.lowercased())
        let writer = try AVAssetWriter(outputURL: out, fileType: fileType)
        // Data di ripresa, luogo e altre informazioni del video (in MP4 solo quelle compatibili).
        writer.metadata = fileType == .mov ? metadata
            : metadata.filter { $0.keySpace == .common || $0.keySpace == .iTunes }
        let w = Int(abs(size.width).rounded()) / 2 * 2
        let h = Int(abs(size.height).rounded()) / 2 * 2
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(target),
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
        ]
        if fps > 0 { compression[AVVideoExpectedSourceFrameRateKey] = Int(fps.rounded()) }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
        ])
        vIn.transform = transform
        vIn.expectsMediaDataInRealTime = false
        guard writer.canAdd(vIn) else { throw CompError("il Mac non accetta le impostazioni HEVC") }
        writer.add(vIn)

        var aOut: AVAssetReaderTrackOutput?
        var aIn: AVAssetWriterInput?
        if let at {
            let aDescs = try await at.load(.formatDescriptions)
            let aDesc = aDescs.first
            let aac = aDesc.map { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC } ?? false
            if aac || fileType == .mov {
                // L'audio si copia così com'è, senza ricodificarlo.
                aOut = AVAssetReaderTrackOutput(track: at, outputSettings: nil)
                aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: aDesc)
            } else {
                let asbd = aDesc.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
                let ch = Int(asbd?.mChannelsPerFrame ?? 2)
                let sr = min(asbd?.mSampleRate ?? 48_000, 48_000)
                aOut = AVAssetReaderTrackOutput(track: at, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: min(ch, 2),
                    AVSampleRateKey: sr,
                    AVEncoderBitRateKey: 256_000,
                ])
            }
            guard let o = aOut, let i = aIn, reader.canAdd(o), writer.canAdd(i) else { throw CompError("audio non gestito") }
            o.alwaysCopiesSampleData = false
            i.expectsMediaDataInRealTime = false
            reader.add(o)
            writer.add(i)
        }

        guard reader.startReading() else { throw reader.error ?? CompError("lettura non avviata") }
        guard writer.startWriting() else { throw writer.error ?? CompError("scrittura non avviata") }
        writer.startSession(atSourceTime: .zero)

        var vDone = false
        var aDone = aIn == nil
        var lastReport = Date.distantPast
        func fail(_ e: Error) -> Error {
            reader.cancelReading()
            writer.cancelWriting()
            return e
        }
        while !(vDone && aDone) {
            if isCancelled() { throw fail(CancellationError()) }
            var did = false
            if !vDone && vIn.isReadyForMoreMediaData {
                did = true
                if let sb = vOut.copyNextSampleBuffer() {
                    if !vIn.append(sb) { throw fail(writer.error ?? CompError("scrittura del video non riuscita")) }
                    let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
                    if total > 0, Date().timeIntervalSince(lastReport) > 0.25 {
                        lastReport = Date()
                        progress(min(max(t / total, 0), 1))
                    }
                } else {
                    if reader.status == .failed { throw fail(reader.error ?? CompError("lettura del video non riuscita")) }
                    vIn.markAsFinished()
                    vDone = true
                }
            }
            if !aDone, let aIn, let aOut, aIn.isReadyForMoreMediaData {
                did = true
                if let sb = aOut.copyNextSampleBuffer() {
                    if !aIn.append(sb) { throw fail(writer.error ?? CompError("scrittura dell'audio non riuscita")) }
                } else {
                    if reader.status == .failed { throw fail(reader.error ?? CompError("lettura dell'audio non riuscita")) }
                    aIn.markAsFinished()
                    aDone = true
                }
            }
            if writer.status == .failed { throw fail(writer.error ?? CompError("scrittura non riuscita")) }
            if !did { usleep(2_000) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CompError("file non completato") }
        progress(1)
    }

    // MARK: Immagini

    static func encodeImage(_ src: URL, to out: URL, type: String, properties: [CFString: Any]) throws {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else { throw CompError("immagine non leggibile") }
        let n = CGImageSourceGetCount(source)
        guard n > 0, let dest = CGImageDestinationCreateWithURL(out as CFURL, type as CFString, n, nil) else {
            throw CompError("il Mac non sa creare questo formato")
        }
        for i in 0..<n {
            CGImageDestinationAddImageFromSource(dest, source, i, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw CompError("salvataggio non riuscito") }
    }

    // MARK: Audio

    static func encodeALAC(_ src: URL, to out: URL, isCancelled: () -> Bool, progress: (Double) -> Void) throws {
        let input = try AVAudioFile(forReading: src)
        let bits = (input.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int) ?? 16
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: input.fileFormat.sampleRate,
            AVNumberOfChannelsKey: input.fileFormat.channelCount,
            AVEncoderBitDepthHintKey: bits,
        ]
        // Il file si chiude da solo alla fine di questa funzione.
        let output = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 65_536) else {
            throw CompError("memoria insufficiente")
        }
        let total = max(Double(input.length), 1)
        while input.framePosition < input.length {
            if isCancelled() { throw CancellationError() }
            try input.read(into: buf)
            if buf.frameLength == 0 { break }
            try output.write(from: buf)
            progress(Double(input.framePosition) / total)
        }
    }

    // MARK: Controllo

    /// nil = tutto bene; altrimenti il motivo per cui la versione nuova NON va usata.
    static func verify(_ c: CompCandidate, output: URL) async -> String? {
        switch c.kind {
        case .video: return await verifyVideo(c.url, output)
        case .photo: return verifyPhoto(c.url, output)
        case .image: return verifyPixels(c.url, output)
        case .audio: return verifySamples(c.url, output)
        }
    }

    static func verifyVideo(_ original: URL, _ output: URL) async -> String? {
        let a = AVURLAsset(url: original), b = AVURLAsset(url: output)
        guard let (da, ta) = try? await a.load(.duration, .tracks) else { return "originale non leggibile" }
        guard let (db, tb) = try? await b.load(.duration, .tracks) else { return "il nuovo video non si apre" }
        guard let vb = tb.first(where: { $0.mediaType == .video }) else { return "il nuovo video non ha immagini" }
        if ta.contains(where: { $0.mediaType == .audio }) && !tb.contains(where: { $0.mediaType == .audio }) {
            return "nel nuovo video manca l'audio"
        }
        let diff = abs(da.seconds - db.seconds)
        guard diff <= max(0.5, da.seconds * 0.01) else {
            return "durata diversa (\(Int(da.seconds)) s contro \(Int(db.seconds)) s)"
        }
        if let va = ta.first(where: { $0.mediaType == .video }),
           let sa = try? await va.load(.naturalSize), let sb = try? await vb.load(.naturalSize),
           abs(abs(sa.width) - abs(sb.width)) > 2 || abs(abs(sa.height) - abs(sb.height)) > 2 {
            return "dimensioni dell'immagine diverse"
        }
        let gen = AVAssetImageGenerator(asset: b)
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        for t in [db.seconds * 0.1, db.seconds * 0.5, max(db.seconds - 1, 0)] {
            do {
                _ = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            } catch {
                return "un fotogramma del nuovo video non si legge"
            }
        }
        return nil
    }

    static func verifyPhoto(_ original: URL, _ output: URL) -> String? {
        guard let s1 = CGImageSourceCreateWithURL(original as CFURL, nil),
              let s2 = CGImageSourceCreateWithURL(output as CFURL, nil),
              let p1 = CGImageSourceCopyPropertiesAtIndex(s1, 0, nil) as? [CFString: Any],
              let p2 = CGImageSourceCopyPropertiesAtIndex(s2, 0, nil) as? [CFString: Any] else { return "la nuova foto non si apre" }
        guard p1[kCGImagePropertyPixelWidth] as? Int == p2[kCGImagePropertyPixelWidth] as? Int,
              p1[kCGImagePropertyPixelHeight] as? Int == p2[kCGImagePropertyPixelHeight] as? Int else { return "dimensioni diverse" }
        guard CGImageSourceCreateImageAtIndex(s2, 0, nil) != nil else { return "la nuova foto non si legge" }
        return nil
    }

    /// Senza perdita: ogni pagina dell'immagine deve avere gli stessi identici pixel.
    static func verifyPixels(_ original: URL, _ output: URL) -> String? {
        guard let s1 = CGImageSourceCreateWithURL(original as CFURL, nil),
              let s2 = CGImageSourceCreateWithURL(output as CFURL, nil) else { return "la nuova immagine non si apre" }
        let n = CGImageSourceGetCount(s1)
        guard n == CGImageSourceGetCount(s2) else { return "numero di pagine diverso" }
        for i in 0..<n {
            guard let a = CGImageSourceCreateImageAtIndex(s1, i, nil),
                  let b = CGImageSourceCreateImageAtIndex(s2, i, nil) else { return "pagina \(i + 1) non leggibile" }
            guard a.width == b.width, a.height == b.height else { return "dimensioni diverse" }
            guard let cs = a.colorSpace, let pa = pixels(a, cs), let pb = pixels(b, cs) else { return "pixel non leggibili" }
            if pa != pb { return "i pixel non sono identici" }
        }
        return nil
    }

    static func pixels(_ img: CGImage, _ cs: CGColorSpace) -> Data? {
        let rgb = cs.model == .rgb
        guard rgb || cs.model == .monochrome else { return nil }
        let alpha: CGImageAlphaInfo = rgb ? .premultipliedLast : .none
        let info = alpha.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 16, bytesPerRow: 0,
                                  space: cs, bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        guard let data = ctx.data else { return nil }
        return Data(bytes: data, count: ctx.bytesPerRow * img.height)
    }

    /// Senza perdita: ogni campione audio deve essere identico.
    static func verifySamples(_ original: URL, _ output: URL) -> String? {
        guard let a = try? AVAudioFile(forReading: original),
              let b = try? AVAudioFile(forReading: output) else { return "il nuovo audio non si apre" }
        let fa = a.processingFormat, fb = b.processingFormat
        guard a.length == b.length, fa.sampleRate == fb.sampleRate, fa.channelCount == fb.channelCount,
              fa.commonFormat == .pcmFormatFloat32, fb.commonFormat == .pcmFormatFloat32 else { return "durata o formato diversi" }
        guard let ba = AVAudioPCMBuffer(pcmFormat: a.processingFormat, frameCapacity: 65_536),
              let bb = AVAudioPCMBuffer(pcmFormat: b.processingFormat, frameCapacity: 65_536) else { return "memoria insufficiente" }
        let channels = Int(a.processingFormat.channelCount)
        while a.framePosition < a.length {
            do {
                try a.read(into: ba)
                try b.read(into: bb)
            } catch {
                return "lettura non riuscita"
            }
            guard ba.frameLength == bb.frameLength, ba.frameLength > 0,
                  let ca = ba.floatChannelData, let cb = bb.floatChannelData else { return "campioni diversi" }
            let bytes = Int(ba.frameLength) * MemoryLayout<Float>.size
            for ch in 0..<channels where memcmp(ca[ch], cb[ch], bytes) != 0 {
                return "il suono non è identico"
            }
        }
        return nil
    }
}
