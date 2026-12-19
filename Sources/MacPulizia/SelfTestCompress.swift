import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import CoreVideo

/// Autotest della sezione «Comprimi»: crea file di prova, li cerca, li comprime,
/// controlla il risultato e rimette tutto com'era.
final class TestBox<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}

extension SelfTest {
    static func waitFor(_ body: @escaping @Sendable () async -> Void) {
        let sem = DispatchSemaphore(value: 0)
        Task.detached { await body(); sem.signal() }
        sem.wait()
    }

    static func compressTest() {
        let fm = FileManager.default
        func fail(_ t: String) -> Never { print("ERRORE comprimi: \(t)"); exit(1) }

        // Soglia di qualità: 1080p a 30 fps non scende mai sotto ~4,3 Mbit/s.
        let floor1080 = CompressScanner.targetBitrate(source: 1_000_000, width: 1920, height: 1080, fps: 30)
        guard floor1080 > 4_000_000, floor1080 < 5_000_000 else { fail("soglia qualità video \(floor1080)") }
        guard CompressScanner.targetBitrate(source: 40_000_000, width: 1920, height: 1080, fps: 30) == 20_000_000 else { fail("metà dei bit") }

        let dir = Safety.home.appendingPathComponent("Movies/pulizia-test-comp")
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let video = dir.appendingPathComponent("prova video.mov")
        let photo = dir.appendingPathComponent("prova foto.jpg")
        let tiff = dir.appendingPathComponent("prova scansione.tiff")
        let wav = dir.appendingPathComponent("prova audio.wav")
        let hevc = dir.appendingPathComponent("prova iphone.mov")
        let pptx = dir.appendingPathComponent("prova presentazione.pptx")
        let pdf = dir.appendingPathComponent("prova scansione.pdf")
        let hiddenLib = dir.appendingPathComponent("Finta.photoslibrary/originals")
        try? fm.createDirectory(at: hiddenLib, withIntermediateDirectories: true)

        waitFor { await makeVideo(video) }
        waitFor { await makeVideo(hevc, codec: .hevc, width: 2560, height: 1440, frames: 60, bitrate: 30_000_000) }
        makeImages(photo: photo, tiff: tiff)
        makeWAV(wav)
        makePresentation(pptx)
        makePDF(pdf)
        guard ZipReader.entries(pptx)?.contains(where: { $0.name == "ppt/media/image1.jpeg" }) == true else { fail("lettura dell'indice zip") }
        try? fm.copyItem(at: wav, to: hiddenLib.appendingPathComponent("dentro-foto.wav"))
        let old = Date().addingTimeInterval(-86_400)
        for u in [video, photo, tiff, wav, hevc, pptx, pdf] {
            guard fm.fileExists(atPath: u.path) else { fail("file di prova non creato: \(u.lastPathComponent)") }
            try? fm.setAttributes([.modificationDate: old], ofItemAtPath: u.path)
        }

        // 1. Ricerca (solo lettura).
        let box = TestBox(CompScanResult())
        waitFor { box.value = await CompressScanner.scan(roots: [dir], limits: .tiny, isCancelled: { false }, progress: { _ in }) }
        let result = box.value
        for s in result.skipped { print("Lasciato da parte: \(s.name) → \(s.reason)") }
        for c in result.candidates { print("Trovato: \(c.name) [\(c.kind.modeLabel)] \(c.detail) · \(Fmt.bytes(c.size)) → ~\(Fmt.bytes(c.estimated))") }
        guard !result.candidates.contains(where: { $0.url.path.contains(".photoslibrary") }),
              !result.skipped.contains(where: { $0.url.path.contains(".photoslibrary") }) else { fail("ha guardato dentro la libreria Foto") }
        let byKind = Dictionary(grouping: result.candidates, by: { $0.kind })
        for k in CompKind.allCases where byKind[k]?.count != 1 { fail("manca il file di prova di tipo \(k.rawValue)") }

        // 2. Compressione, controllo e originale nel Cestino.
        let op = UUID()
        var entries: [LogEntry] = []
        for c in result.candidates {
            let outBox = TestBox(Compressor.Outcome())
            waitFor { outBox.value = await Compressor.process(c, operationID: op, isCancelled: { false }, progress: { _ in }) }
            let out = outBox.value
            guard let e = out.entry else {
                let err = out.error ?? "?"
                if !c.kind.lossless && err.hasPrefix("Compressione non riuscita") {
                    // Le macchine virtuali di GitHub a volte non hanno il codificatore HEVC.
                    print("AVVISO: \(c.name) non compresso su questa macchina di prova: \(err)")
                    continue
                }
                fail("\(c.name): \(err)")
            }
            guard let rep = e.replacementPath, fm.fileExists(atPath: rep), fm.fileExists(atPath: e.trashPath),
                  out.newSize > 0, out.newSize < c.size else { fail("\(c.name): risultato non valido") }
            print("Compresso: \(c.name) \(Fmt.bytes(c.size)) → \(Fmt.bytes(out.newSize)) (\((rep as NSString).lastPathComponent))")
            entries.append(e)
        }
        guard entries.contains(where: { $0.name == "prova presentazione.pptx" }),
              entries.contains(where: { $0.name == "prova scansione.pdf" }) else { fail("documento e PDF devono riuscire") }
        if let v = result.candidates.first(where: { $0.kind == .videoStrong }), v.targetWidth != 1920 || v.targetHeight != 1080 {
            fail("il video 2560×1440 deve diventare 1920×1080, non \(v.targetWidth)×\(v.targetHeight)")
        }
        guard entries.contains(where: { $0.name == "prova audio.wav" }),
              entries.contains(where: { $0.name == "prova scansione.tiff" }) else { fail("le compressioni senza perdita devono riuscire") }
        guard fm.fileExists(atPath: dir.appendingPathComponent("prova audio.m4a").path),
              !fm.fileExists(atPath: wav.path) else { fail("audio non sostituito") }

        // 3. Ripristino: torna l'originale, la versione compressa va nel Cestino.
        for e in entries {
            if let err = Cleaner.restore(e) { fail("ripristino \(e.name): \(err)") }
            let size = (try? fm.attributesOfItem(atPath: e.originalPath)[.size] as? NSNumber)?.int64Value
            guard size == e.size else { fail("\(e.name) non è tornato identico") }
            if let rep = e.replacementPath, rep != e.originalPath, fm.fileExists(atPath: rep) { fail("versione compressa rimasta: \(rep)") }
        }
        Compressor.clearWorkDir()
        try? fm.removeItem(at: dir)
        print("Comprimi: ricerca, compressione, controllo e ripristino ok")
    }

    // MARK: File di prova

    /// Video H.264 720p di 3 secondi con immagini "rumorose" (pesanti) e audio AAC.
    static func makeVideo(_ url: URL, codec: AVVideoCodecType = .h264, width: Int = 1280, height: Int = 720,
                          frames: Int = 90, bitrate: Int = 20_000_000) async {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let w = width, h = height, fps: Int32 = 30
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate],
        ])
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 44_100, AVEncoderBitRateKey: 128_000,
        ])
        aIn.expectsMediaDataInRealTime = false
        writer.add(vIn)
        writer.add(aIn)
        guard writer.startWriting() else { print("video di prova: \(String(describing: writer.error))"); return }
        writer.startSession(atSourceTime: .zero)

        let audio = sineSampleBuffer(seconds: Int(frames) / Int(fps))
        var frame = 0
        var audioDone = audio == nil
        if audio == nil { aIn.markAsFinished() }
        while frame < frames || !audioDone {
            var did = false
            if frame < frames, vIn.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool {
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                if let pb {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        arc4random_buf(base, CVPixelBufferGetBytesPerRow(pb) * h)
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
                }
                frame += 1
                if frame == frames { vIn.markAsFinished() }
                did = true
            }
            if !audioDone, aIn.isReadyForMoreMediaData, let audio {
                aIn.append(audio)
                aIn.markAsFinished()
                audioDone = true
                did = true
            }
            if writer.status == .failed { print("video di prova: \(String(describing: writer.error))"); return }
            if !did { usleep(2_000) }
        }
        await writer.finishWriting()
        print("Video di prova: \(writer.status == .completed ? "creato" : "errore \(String(describing: writer.error))")")
    }

    static func sineSampleBuffer(seconds: Int) -> CMSampleBuffer? {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true) else { return nil }
        let frames = AVAudioFrameCount(44_100 * seconds)
        guard let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames), let data = pcm.int16ChannelData else { return nil }
        pcm.frameLength = frames
        for i in 0..<Int(frames) {
            let v = Int16(8_000 * sin(Double(i) * 2 * .pi * 440 / 44_100))
            data[0][i * 2] = v
            data[0][i * 2 + 1] = v
        }
        var sb: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                   refcon: nil, formatDescription: fmt.formatDescription, sampleCount: CMItemCount(frames),
                                   sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                                   sampleSizeArray: nil, sampleBufferOut: &sb) == noErr, let sb else { return nil }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(sb, blockBufferAllocator: kCFAllocatorDefault,
                                                             blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0,
                                                             bufferList: pcm.audioBufferList) == noErr else { return nil }
        return sb
    }

    /// Foto JPEG di alta qualità (con un po' di "grana") e TIFF non compresso con una sfumatura.
    static func makeImages(photo: URL, tiff: URL) {
        let w = 2000, h = 1500
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let bpr = ctx.bytesPerRow
        for y in 0..<h {
            for x in 0..<w {
                let p = y * bpr + x * 4
                data[p] = UInt8((x * 255) / w)
                data[p + 1] = UInt8((y * 255) / h)
                data[p + 2] = 128
                data[p + 3] = 255
            }
        }
        if let smooth = ctx.makeImage() {
            write(smooth, to: tiff, type: UTType.tiff.identifier,
                  props: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]])
        }
        for y in 0..<h {
            for x in 0..<w {
                let p = y * bpr + x * 4
                data[p + 2] = UInt8.random(in: 60...200)
            }
        }
        if let grainy = ctx.makeImage() {
            write(grainy, to: photo, type: UTType.jpeg.identifier, props: [kCGImageDestinationLossyCompressionQuality: 1.0])
        }
    }

    /// Immagine «granulosa» (pesante da comprimere) della misura voluta.
    static func grainyImage(width w: Int, height h: Int) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let bpr = ctx.bytesPerRow
        for y in 0..<h {
            for x in 0..<w {
                let p = y * bpr + x * 4
                data[p] = UInt8((x * 255) / w)
                data[p + 1] = UInt8((y * 255) / h)
                data[p + 2] = UInt8.random(in: 60...200)
                data[p + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    /// Finta presentazione PowerPoint (zip) con una foto molto grande dentro.
    static func makePresentation(_ url: URL) {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("prova-pptx-\(UUID().uuidString)")
        let media = dir.appendingPathComponent("ppt/media")
        try? fm.createDirectory(at: media, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dir.appendingPathComponent("ppt/slides"), withIntermediateDirectories: true)
        try? #"<?xml version="1.0"?><Types/>"#.write(to: dir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
        try? "<p:sld>Diapositiva di prova</p:sld>".write(to: dir.appendingPathComponent("ppt/slides/slide1.xml"), atomically: true, encoding: .utf8)
        if let img = grainyImage(width: 3200, height: 2400) {
            write(img, to: media.appendingPathComponent("image1.jpeg"), type: UTType.jpeg.identifier,
                  props: [kCGImageDestinationLossyCompressionQuality: 1.0])
        }
        try? Compressor.runTool("/usr/bin/zip", ["-r", "-q", url.path, "."], cwd: dir)
        try? fm.removeItem(at: dir)
    }

    /// PDF di una pagina con una «scansione» pesante.
    static func makePDF(_ url: URL) {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let img = grainyImage(width: 2480, height: 3508),
              let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        ctx.beginPDFPage(nil)
        ctx.draw(img, in: box)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    static func write(_ img: CGImage, to url: URL, type: String, props: [CFString: Any]) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        CGImageDestinationFinalize(dest)
    }

    /// WAV 16 bit stereo di 5 secondi.
    static func makeWAV(_ url: URL) {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings) else { return }
        let frames = AVAudioFrameCount(44_100 * 5)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = frames
        for i in 0..<Int(frames) {
            let v = Float(0.3 * sin(Double(i) * 2 * .pi * 330 / 44_100))
            // Valori esatti a 16 bit, così il controllo campione per campione è significativo.
            let q = (v * 32_768).rounded() / 32_768
            ch[0][i] = q
            ch[1][i] = q
        }
        try? file.write(from: buf)
    }
}
