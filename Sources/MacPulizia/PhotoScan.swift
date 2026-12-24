import Foundation
import AppKit
import Photos
import Vision

// Sezione «Foto» (1.11.0): qui c'è SOLO L'ANALISI (l'eliminazione, dalla 1.12.0, sta in PhotoDelete.swift). Si usa PhotoKit, lo strumento ufficiale di Apple: i file dentro
// la libreria non si aprono mai. Qui non c'è nessuna richiesta di modifica e nessuna richiesta può usare la rete:
// scripts/make-app.sh controlla entrambe le cose e ferma la compilazione se cambiano.

/// Una foto o un video della libreria, con quello che ne ha capito l'analisi.
struct PhotoItem: Identifiable, Equatable {
    let id: String
    var name: String
    var date: Date?
    /// Peso dell'originale (anche se è solo su iCloud). nil = Foto non lo comunica.
    var bytes: Int64?
    var width = 0
    var height = 0
    var isVideo = false
    var duration: TimeInterval = 0
    var favorite = false
    var edited = false
    var screenshot = false
    var document = false
    var sharpness: Double?
    /// Giudizio estetico di macOS, da -1 a 1 (da macOS 15).
    var beauty: Double?
    /// false = sul Mac non c'è nemmeno una miniatura: per guardarla bisognerebbe scaricarla.
    var seen = false

    var blurry: Bool {
        guard !isVideo, !screenshot, !document, !favorite, let s = sharpness else { return false }
        return s < PhotoMath.blurLimit
    }
}

struct PhotoGroup: Identifiable, Equatable {
    var id: String { items.first?.id ?? "" }
    let items: [PhotoItem]
    /// Quella che conviene tenere: preferita, poi modificata da te, poi la più bella e nitida.
    var best: String? {
        items.max { a, b in
            if a.favorite != b.favorite { return b.favorite }
            if a.edited != b.edited { return b.edited }
            let sa = a.sharpness ?? 0, sb = b.sharpness ?? 0
            // Una molto più nitida vince sempre; altrimenti decide il giudizio estetico.
            if min(sa, sb) < PhotoMath.blurLimit, max(sa, sb) > 2 * min(sa, sb) { return sa < sb }
            let ba = a.beauty ?? 0, bb = b.beauty ?? 0
            if ba != bb { return ba < bb }
            return sa < sb
        }?.id
    }
    /// Quelle da togliere se si tiene la consigliata. Le preferite non si scelgono mai da sole.
    var others: [PhotoItem] { let b = best; return items.filter { $0.id != b && !$0.favorite } }
    /// Il peso di tutte tranne quella da tenere.
    var extraBytes: Int64 { items.filter { $0.id != best }.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// Il risultato grezzo dell'analisi: le «impronte» servono a rifare i gruppi quando cambi la precisione.
struct PhotoScanResult {
    var items: [PhotoItem] = []
    var prints: [String: VNFeaturePrintObservation] = [:]
}

enum PhotoLibrary {
    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    static var allowed: Bool { status == .authorized || status == .limited }
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!

    /// Apple non offre un permesso di sola lettura: per leggere le foto esiste solo quello completo.
    static func askPermission() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    private final class ImageBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: CGImage?
        var image: CGImage? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }

    /// L'immagine già presente sul Mac, senza mai scaricare da iCloud. Da chiamare fuori dal thread principale.
    /// Prima si chiede una versione buona; se l'originale è solo su iCloud ci si accontenta della miniatura.
    static func localImage(_ asset: PHAsset, side: CGFloat) -> CGImage? {
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = false
            o.deliveryMode = mode
            o.resizeMode = .fast
            o.version = .current
            let box = ImageBox()
            let sem = DispatchSemaphore(value: 0)
            let req = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                            contentMode: .aspectFit, options: o) { image, _ in
                box.image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                sem.signal()
            }
            // Foto a volte non risponde: dopo 10 secondi si passa oltre, così l'analisi non resta bloccata.
            if sem.wait(timeout: .now() + 10) == .timedOut { PHImageManager.default().cancelImageRequest(req) }
            if let img = box.image { return img }
        }
        return nil
    }

    static func localImage(id: String, side: CGFloat) -> CGImage? {
        guard allowed, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        return localImage(asset, side: side)
    }
}

/// Legge la libreria e guarda le miniature con gli strumenti di macOS (Vision). Tutto resta sul Mac.
final class PhotoScanner: @unchecked Sendable {
    /// Etichette di Vision che indicano la foto di un foglio.
    static let documentLabels: Set<String> = ["document", "receipt", "printed_page", "handwriting", "check", "identity_document"]

    private let isCancelled: () -> Bool
    private let progress: (Int, Int) -> Void
    private let lock = NSLock()
    private var next = 0
    private var done = 0
    private var result = PhotoScanResult()

    init(isCancelled: @escaping () -> Bool, progress: @escaping (Int, Int) -> Void) {
        self.isCancelled = isCancelled
        self.progress = progress
    }

    func run() -> PhotoScanResult {
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { a, _, _ in
            if a.mediaType == .image || a.mediaType == .video { assets.append(a) }
        }
        let total = assets.count
        progress(0, total)
        guard total > 0 else { return result }
        let all = assets
        // Pochi alla volta: il Mac resta usabile durante l'analisi.
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            while !isCancelled(), let i = takeNext(total) {
                autoreleasepool {
                    let (item, print) = Self.look(at: all[i])
                    store(item, print, total)
                }
            }
        }
        result.items.sort { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        return result
    }

    private func takeNext(_ total: Int) -> Int? {
        lock.lock(); defer { lock.unlock() }
        guard next < total else { return nil }
        next += 1
        return next - 1
    }

    private func store(_ item: PhotoItem, _ print: VNFeaturePrintObservation?, _ total: Int) {
        lock.lock()
        result.items.append(item)
        if let print { result.prints[item.id] = print }
        done += 1
        let d = done
        lock.unlock()
        if d % 20 == 0 || d == total { progress(d, total) }
    }

    static func look(at asset: PHAsset) -> (PhotoItem, VNFeaturePrintObservation?) {
        let resources = PHAssetResource.assetResources(for: asset)
        let main = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
        var item = PhotoItem(id: asset.localIdentifier, name: main?.originalFilename ?? "Senza nome", date: asset.creationDate)
        item.bytes = size(of: resources)
        item.width = asset.pixelWidth
        item.height = asset.pixelHeight
        item.isVideo = asset.mediaType == .video
        item.duration = asset.duration
        item.favorite = asset.isFavorite
        item.edited = asset.hasAdjustments
        item.screenshot = !item.isVideo && (asset.mediaSubtypes.contains(.photoScreenshot) || looksLikeScreenshot(item.name))
        // Dei video interessa solo il peso; gli screenshot si riconoscono già senza guardarli.
        guard !item.isVideo, !item.screenshot, let image = PhotoLibrary.localImage(asset, side: 512) else { return (item, nil) }
        item.seen = true
        if max(image.width, image.height) >= PhotoMath.minSideForSharpness, let g = gray(image) {
            item.sharpness = PhotoMath.sharpness(g.pixels, width: g.width, height: g.height)
        }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let featurePrint = VNGenerateImageFeaturePrintRequest()
        // Versione fissa: i valori di somiglianza cambiano da una versione all'altra.
        featurePrint.revision = VNGenerateImageFeaturePrintRequestRevision2
        try? handler.perform([featurePrint])
        let classify = VNClassifyImageRequest()
        try? handler.perform([classify])
        let paper = (classify.results ?? []).filter { documentLabels.contains($0.identifier) }.map { Double($0.confidence) }.max() ?? 0
        var utility = false
        if #available(macOS 15.0, *) {
            let scores = VNCalculateImageAestheticsScoresRequest()
            try? handler.perform([scores])
            if let s = scores.results?.first {
                item.beauty = Double(s.overallScore)
                utility = s.isUtility
            }
        }
        item.document = paper >= 0.7 || (utility && paper >= 0.3)
        return (item, featurePrint.results?.first)
    }

    /// I nomi che macOS e iPhone danno agli screenshot, in italiano e in inglese.
    static func looksLikeScreenshot(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["screenshot", "screen shot", "schermata", "istantanea"].contains { n.hasPrefix($0) }
    }

    /// Peso di tutti i file dell'elemento. `dataSize` è pubblico da macOS 27: si legge per nome perché l'app si compila
    /// con strumenti più vecchi. Sulle versioni precedenti Apple non dice il peso, e resta «sconosciuto».
    private static func size(of resources: [PHAssetResource]) -> Int64? {
        var total: Int64 = 0
        for r in resources {
            guard r.responds(to: NSSelectorFromString("dataSize")),
                  let n = r.value(forKey: "dataSize") as? NSNumber else { continue }
            total += n.int64Value
        }
        return total > 0 ? total : nil
    }

    private static func gray(_ image: CGImage) -> (pixels: [UInt8], width: Int, height: Int)? {
        let scale = min(1, 512 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (pixels, w, h) : nil
    }
}
