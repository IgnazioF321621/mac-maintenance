import Foundation
import Vision
import ImageIO
import CoreGraphics
import PDFKit

/// Legge il testo dentro le scansioni (immagini e PDF fatti solo di immagini) con il
/// riconoscimento del testo incorporato in macOS. Tutto resta sul Mac.
enum OCR {
    /// Estensioni che possono essere scansioni.
    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "bmp", "gif", "jp2", "efx", "jfx"]
    static let maxSide: CGFloat = 2000

    static func text(in image: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["it-IT", "en-US"]
        // Serve solo l'inizio del documento: di una pagina verticale si legge la metà alta (il doppio più veloce).
        if image.height > image.width { req.regionOfInterest = CGRect(x: 0, y: 0.5, width: 1, height: 0.5) }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([req]) } catch { return "" }
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    /// Testo della prima pagina di un'immagine (o di un fax eFax).
    static func text(ofImageAt url: URL) -> String {
        guard let img = image(at: url) else { return "" }
        return text(in: img)
    }

    /// Testo della prima pagina di un PDF senza testo (scansione).
    static func text(of page: PDFPage) -> String {
        guard let img = image(of: page) else { return "" }
        return text(in: img)
    }

    static func image(at url: URL) -> CGImage? {
        if let first = Converter.efxPages(url)?.first { return Converter.efxPageImage(first) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: Int(maxSide),
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func image(of page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 1, box.height > 1 else { return nil }
        let scale = min(maxSide / max(box.width, box.height), 4)
        let w = Int(box.width * scale), h = Int(box.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }
}
