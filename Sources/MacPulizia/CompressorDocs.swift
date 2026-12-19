import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import PDFKit

/// Documenti (PowerPoint, Keynote, Word…) e PDF: si alleggeriscono solo foto e video al loro interno.
extension Compressor {
    private static var files: FileManager { FileManager.default }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? files.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Esegue uno strumento di macOS (zip, unzip) e aspetta la fine.
    static func runTool(_ path: String, _ args: [String], cwd: URL? = nil) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        p.standardError = err
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let name = (path as NSString).lastPathComponent
            throw CompError("\(name) ha risposto \(p.terminationStatus): \(String(decoding: errData.prefix(300), as: UTF8.self))")
        }
    }

    // MARK: Documenti

    static func encodeDocument(_ c: CompCandidate, to out: URL, isCancelled: @escaping () -> Bool,
                               progress: @escaping (Double) -> Void) async throws {
        guard let entries = ZipReader.entries(c.url) else { throw CompError("archivio non leggibile") }
        let media = CompressScanner.heavyMedia(entries)
        guard !media.isEmpty else { throw CompError("nessuna foto o video da alleggerire") }
        try? files.removeItem(at: out)
        try files.copyItem(at: c.url, to: out)
        let dir = newWorkURL(ext: "cartella", prefix: "documento-")
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: dir) }

        // 1. Si estraggono solo le foto e i video pesanti.
        var start = 0
        while start < media.count {
            let chunk = media[start..<min(start + 100, media.count)].map { $0.name }
            try runTool("/usr/bin/unzip", ["-o", "-qq", out.path] + chunk + ["-d", dir.path])
            start += 100
        }

        // 2. Ognuno si alleggerisce; si tiene la versione nuova solo se pesa davvero meno.
        var changed: [String] = []
        for (i, e) in media.enumerated() {
            if isCancelled() { throw CancellationError() }
            progress(Double(i) / Double(media.count) * 0.95)
            let file = dir.appendingPathComponent(e.name)
            let before = fileSize(file)
            guard before > 0 else { continue }
            let ext = file.pathExtension.lowercased()
            if CompressScanner.docVideoExt.contains(ext) {
                let tmp = newWorkURL(ext: file.pathExtension, prefix: "video-documento-")
                defer { try? files.removeItem(at: tmp) }
                guard await shrinkEmbeddedVideo(file, to: tmp, isCancelled: isCancelled) else { continue }
                if Double(fileSize(tmp)) < Double(before) * 0.8 {
                    try files.removeItem(at: file)
                    try files.moveItem(at: tmp, to: file)
                    changed.append(e.name)
                }
            } else if let data = shrinkImage(file), Double(data.count) < Double(before) * 0.85 {
                try data.write(to: file, options: .atomic)
                changed.append(e.name)
            }
        }
        guard !changed.isEmpty else { throw CompError("le foto e i video dentro non si potevano alleggerire") }

        // 3. Le versioni nuove sostituiscono le vecchie dentro la copia del documento (il resto non si tocca).
        start = 0
        while start < changed.count {
            let chunk = Array(changed[start..<min(start + 100, changed.count)])
            try runTool("/usr/bin/zip", ["-0", "-q", out.path] + chunk, cwd: dir)
            start += 100
        }
        progress(1)
    }

    /// Foto più grandi di 2560 pixel → 2560 pixel; JPEG/HEIC molto pesanti → qualità 0,82. Stesso formato e stesso nome.
    static func shrinkImage(_ file: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(src) == 1,
              let type = CGImageSourceGetType(src) as String?,
              var props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        let lossy = type == UTType.jpeg.identifier || type == UTType.heic.identifier
        let isTIFF = type == UTType.tiff.identifier
        let bytes = fileSize(file)
        let resize = max(w, h) > 2560
        if !resize {
            guard lossy, Double(bytes) / Double(w * h) > 0.6 else { return nil }
        }
        let image: CGImage?
        if resize {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560,
                kCGImageSourceCreateThumbnailWithTransform: false,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let image else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        props.removeValue(forKey: kCGImagePropertyPixelWidth)
        props.removeValue(forKey: kCGImagePropertyPixelHeight)
        if lossy { props[kCGImageDestinationLossyCompressionQuality] = 0.82 }
        if isTIFF {
            var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Video dentro un documento → H.264 (si apre ovunque, anche su PowerPoint per Windows), al massimo Full HD.
    static func shrinkEmbeddedVideo(_ file: URL, to out: URL, isCancelled: @escaping () -> Bool) async -> Bool {
        let asset = AVURLAsset(url: file)
        guard let tracks = try? await asset.load(.tracks) else { return false }
        let videos = tracks.filter { $0.mediaType == .video }
        guard videos.count == 1, tracks.filter({ $0.mediaType == .audio }).count <= 1,
              let (rate, size, fps, descs) = try? await videos[0].load(.estimatedDataRate, .naturalSize, .nominalFrameRate, .formatDescriptions),
              let desc = descs.first, !CompressScanner.isHDR(desc), fps <= 61 else { return false }
        let (tw, th) = CompressScanner.fullHD(width: abs(size.width), height: abs(size.height))
        let target = Double(tw * th) * Double(max(min(fps, 60), 24)) * 0.09
        guard rate <= 0 || target < Double(rate) * 0.8 else { return false }
        let cand = CompCandidate(url: file, kind: .videoStrong, size: fileSize(file), estimated: 0, detail: "",
                                 modified: nil, targetBitrate: target, targetWidth: tw, targetHeight: th, useH264: true)
        do {
            try await encodeVideo(cand, to: out, limit: nil, isCancelled: isCancelled, progress: { _ in })
        } catch {
            return false
        }
        return await verifyVideo(file, out, width: tw, height: th) == nil
    }

    static func verifyDocument(_ original: URL, _ output: URL) -> String? {
        do {
            try runTool("/usr/bin/unzip", ["-tqq", output.path])
        } catch {
            return "l'archivio del documento nuovo non è integro"
        }
        guard let a = ZipReader.entries(original), let b = ZipReader.entries(output) else { return "il documento nuovo non si legge" }
        guard Set(a.map { $0.name }) == Set(b.map { $0.name }) else { return "il contenuto del documento è cambiato" }
        return nil
    }

    // MARK: PDF

    static func encodePDF(_ src: URL, to out: URL) throws {
        guard let doc = PDFDocument(url: src) else { throw CompError("PDF non leggibile") }
        let ok = doc.write(to: out, withOptions: [
            .saveImagesAsJPEGOption: true,
            .optimizeImagesForScreenOption: true,
        ])
        guard ok else { throw CompError("salvataggio del PDF non riuscito") }
    }

    static func verifyPDF(_ original: URL, _ output: URL) -> String? {
        guard let a = PDFDocument(url: original), let b = PDFDocument(url: output) else { return "il nuovo PDF non si apre" }
        guard a.pageCount == b.pageCount else { return "numero di pagine diverso" }
        for i in 0..<min(a.pageCount, 5) {
            let ta = a.page(at: i)?.string ?? "", tb = b.page(at: i)?.string ?? ""
            if Double(tb.count) < Double(ta.count) * 0.9 { return "nel nuovo PDF manca del testo (pagina \(i + 1))" }
        }
        return nil
    }
}
