import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// «Converti»: formati vecchi o poco comuni → JPEG (foto) o PDF (fax, scansioni, documenti).
/// Il tipo si riconosce dal contenuto, non dall'estensione (es. un .efx che dentro è un TIFF da fax).
/// La conversione si prova prima in un file temporaneo, così l'anteprima mostra il peso vero.
/// Poi il file nuovo va accanto all'originale e l'originale va nel Cestino (si ripristina da Cronologia).
enum Converter {
    enum Target: String {
        case jpeg = "JPEG", pdf = "PDF"
        var ext: String { self == .jpeg ? "jpg" : "pdf" }
    }

    struct Item: Identifiable {
        let id: Int
        let url: URL
        let size: Int64
        /// Cosa c'è dentro, in parole semplici (es. «Fax TIFF, 3 pagine»).
        var what: String
        /// nil = non convertibile (il motivo è in `why`).
        var target: Target?
        var why: String = ""
        var tmp: URL?
        var newSize: Int64?
        var include = true

        /// Tipo riconosciuto dal contenuto quando il file non ha estensione (es. un Word senza «.docx»).
        var sniffed = ""
        var ext: String { Renamer.realExt(url).isEmpty ? sniffed : Renamer.realExt(url) }
        var ready: Bool { target != nil && tmp != nil }
        var saving: Int64 { max(0, size - (newSize ?? size)) }
    }

    /// Estensioni già comode e leggere: non si propongono.
    static let modern: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "pdf", "mov", "mp4", "m4v", "m4a", "mp3", "aac",
                                      "docx", "xlsx", "pptx", "pages", "numbers", "key", "txt", "md", "csv", "zip", "dmg",
                                      "pkg", "app", "html", "htm", "json", "xml", "ics", "vcf", "eml", "webloc", "icns", "ico",
                                      "svg", "epub", "mobi", "srt", "log", "plist"]
    /// Immagini che macOS legge e che pesano più del necessario.
    static let imageExts: Set<String> = ["tif", "tiff", "bmp", "gif", "psd", "tga", "jp2", "j2k", "webp", "pict", "pct",
                                         "pcx", "dib", "sgi", "exr", "pbm", "pgm", "ppm", "dng", "cr2", "nef", "arw", "orf", "raf"]
    /// Documenti di testo che macOS sa leggere e trasformare in PDF.
    static let docExts: Set<String> = ["doc", "docx", "rtf", "rtfd", "odt", "wordml", "webarchive"]
    /// Formati vecchi che conviene segnalare anche quando non si possono convertire.
    static let legacyExts: Set<String> = ["efx", "jfx", "fax", "g3", "g4", "wpd", "wps", "xps", "oxps", "djvu", "djv",
                                          "mdi", "wri", "sxw", "lwp", "qxd", "pub", "pmd"]

    static let maxFiles = 3000
    static var workDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Neatnik-converti", isDirectory: true)
    }

    // MARK: Ricerca

    struct Found { var items: [Item] = []; var tooMany = false; var skipped = 0 }

    /// Solo i file trascinati (1.8.0).
    static func find(files: [URL]) -> Found {
        var out = Found()
        for u in files {
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard v?.isRegularFile == true, v?.isSymbolicLink != true, !Safety.isProtected(u) else { continue }
            if modern.contains(Renamer.realExt(u)) { continue }
            if Safety.isCloudOnly(u) { out.skipped += 1; continue }
            guard let item = inspect(u, id: out.items.count, size: Int64(v?.fileSize ?? 0)) else { continue }
            out.items.append(item)
            if out.items.count >= maxFiles { out.tooMany = true; break }
        }
        return out
    }

    static func find(in root: URL, recursive: Bool) -> Found {
        var out = Found()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey]
        var stack = [root]
        while let dir = stack.popLast() {
            let list = FolderReader.list(dir, keys: keys)
            for u in list.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let v = try? u.resourceValues(forKeys: Set(keys))
                if v?.isSymbolicLink == true || Safety.isProtected(u) { continue }
                if v?.isDirectory == true {
                    if recursive && v?.isPackage != true && !Renamer.isProject(u) { stack.append(u) }
                    continue
                }
                guard v?.isRegularFile == true else { continue }
                let ext = Renamer.realExt(u)
                if modern.contains(ext) { continue }
                if Safety.isCloudOnly(u) { out.skipped += 1; continue }
                guard let item = inspect(u, id: out.items.count, size: Int64(v?.fileSize ?? 0)) else { continue }
                out.items.append(item)
                if out.items.count >= maxFiles { out.tooMany = true; return out }
            }
        }
        return out
    }

    /// Guarda dentro il file e decide cosa si può fare. nil = non interessa (formato normale che non serve convertire).
    static func inspect(_ u: URL, id: Int, size: Int64) -> Item? {
        let ext = Renamer.realExt(u)
        let head = firstBytes(u, 16)
        // PDF con un'altra estensione: basta dargli il nome giusto.
        if head.starts(with: Array("%PDF".utf8)) {
            return Item(id: id, url: u, size: size, what: "PDF con un'altra estensione", target: .pdf)
        }
        // Fax eFax (.efx): intestazione chiusa seguita da normali JPEG (pagine intere o strisce).
        if let pages = efxPages(u), !pages.isEmpty {
            let single = pages.count == 1 && pages[0].count == 1 && !pages[0][0].data.isEmpty   // un solo JPEG
            let kind = isPaperMaster(firstBytes(u, 64)) ? "Scansione PaperMaster" : "Fax eFax"
            return Item(id: id, url: u, size: size, what: kind + (pages.count > 1 ? ", \(pages.count) pagine" : ""),
                        target: single ? .jpeg : .pdf)
        }
        if let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let type = CGImageSourceGetType(src) as String?, CGImageSourceGetCount(src) > 0 {
            let pages = CGImageSourceGetCount(src)
            let t = UTType(type)
            // Immagini già leggere (JPEG, HEIC, PNG) con un'estensione strana: niente da guadagnare, salvo i fax.
            if t?.conforms(to: .jpeg) == true || t?.conforms(to: .heic) == true || t?.conforms(to: .png) == true {
                return imageExts.contains(ext) || legacyExts.contains(ext)
                    ? Item(id: id, url: u, size: size, what: "Immagine \(t?.preferredFilenameExtension?.uppercased() ?? "")", target: .jpeg)
                    : nil
            }
            if t?.conforms(to: .gif) == true && pages > 1 { return nil }   // GIF animate: restano come sono
            let name = t?.localizedDescription ?? "Immagine"
            let bilevel = isBilevel(src)
            let what = (bilevel ? "Scansione o fax in bianco e nero" : name) + (pages > 1 ? ", \(pages) pagine" : "")
            return Item(id: id, url: u, size: size, what: what, target: pages > 1 || bilevel ? .pdf : .jpeg)
        }
        if docExts.contains(ext) {
            return Item(id: id, url: u, size: size, what: "Documento \(ext.uppercased())", target: .pdf)
        }
        // Senza estensione: si guarda dentro (Word, RTF, OpenDocument).
        if ext.isEmpty, let k = Renamer.sniffExtension(u), docExts.contains(k) {
            var it = Item(id: id, url: u, size: size, what: "Documento \(k.uppercased()) senza estensione", target: .pdf)
            it.sniffed = k
            return it
        }
        if legacyExts.contains(ext) {
            var it = Item(id: id, url: u, size: size, what: "File \(ext.uppercased())", target: nil)
            it.why = ext == "efx" || ext == "jfx"
                ? "Fax eFax senza pagine leggibili: aprilo con eFax Messenger e salvalo in PDF."
                : "Formato che macOS non sa leggere: serve il programma originale."
            return it
        }
        return nil
    }

    static func firstBytes(_ u: URL, _ n: Int) -> [UInt8] {
        guard let h = try? FileHandle(forReadingFrom: u) else { return [] }
        defer { try? h.close() }
        return [UInt8]((try? h.read(upToCount: n)) ?? Data())
    }

    /// Bianco e nero puro (1 bit) o grigi: tipico di fax e scansioni di documenti.
    static func isBilevel(_ src: CGImageSource) -> Bool {
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        let depth = p[kCGImagePropertyDepth] as? Int ?? 8
        let model = p[kCGImagePropertyColorModel] as? String
        return depth <= 1 || (model == (kCGImagePropertyColorModelGray as String) && depth <= 8)
    }

    // MARK: Conversione in un file temporaneo

    /// Converte nella cartella temporanea. Per le immagini a una pagina in bianco e nero prova JPEG e PDF e tiene il più leggero.
    static func prepare(_ item: Item) -> (URL, Int64, Target)? {
        guard let target = item.target else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        let base = workDir.appendingPathComponent(UUID().uuidString)
        if firstBytes(item.url, 4).starts(with: Array("%PDF".utf8)) {
            let dst = base.appendingPathExtension("pdf")
            guard (try? fm.copyItem(at: item.url, to: dst)) != nil else { return nil }
            return (dst, item.size, .pdf)
        }
        if let pages = efxPages(item.url), !pages.isEmpty {
            if pages.count == 1 && pages[0].count == 1 && !pages[0][0].data.isEmpty {
                // Una pagina in un solo JPEG: lo si tiene così com'è (nessuna perdita di qualità).
                let dst = base.appendingPathExtension("jpg")
                guard (try? pages[0][0].data.write(to: dst)) != nil else { return nil }
                return (dst, fileSize(dst), .jpeg)
            }
            let dst = base.appendingPathExtension("pdf")
            guard writePDF(efxPages: pages, to: dst) else { return nil }
            return (dst, fileSize(dst), .pdf)
        }
        if let src = CGImageSourceCreateWithURL(item.url as CFURL, nil), CGImageSourceGetCount(src) > 0 {
            var tries: [(URL, Target)] = []
            if CGImageSourceGetCount(src) == 1 {
                let j = base.appendingPathExtension("jpg")
                if writeJPEG(src, to: j) { tries.append((j, .jpeg)) }
            }
            if target == .pdf || CGImageSourceGetCount(src) > 1 || isBilevel(src) {
                let p = base.appendingPathExtension("pdf")
                if writePDF(src, to: p) { tries.append((p, .pdf)) }
            }
            let sized = tries.map { ($0.0, fileSize($0.0), $0.1) }.filter { $0.1 > 0 }
            guard let best = sized.min(by: { $0.1 < $1.1 }) else { return nil }
            for s in sized where s.0 != best.0 { try? fm.removeItem(at: s.0) }
            return best
        }
        return nil
    }

    /// Apre un documento di testo; il tipo si dice esplicitamente, così funziona anche senza estensione.
    static func readDocument(_ url: URL, ext: String) -> NSAttributedString? {
        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        switch ext {
        case "docx": opts[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        case "doc": opts[.documentType] = NSAttributedString.DocumentType.docFormat
        case "rtf": opts[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": opts[.documentType] = NSAttributedString.DocumentType.rtfd
        case "odt": opts[.documentType] = NSAttributedString.DocumentType.openDocument
        case "wordml": opts[.documentType] = NSAttributedString.DocumentType.wordML
        case "webarchive": opts[.documentType] = NSAttributedString.DocumentType.webArchive
        default: break
        }
        return try? NSAttributedString(url: url, options: opts, documentAttributes: nil)
    }

    /// Documenti (DOC, RTF, ODT…): si impagina in A4 e si stampa in PDF. Va fatto sul thread principale.
    @MainActor
    static func prepareDocument(_ item: Item) -> (URL, Int64, Target)? {
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let dst = workDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        guard let text = readDocument(item.url, ext: item.ext), text.length > 0 else { return nil }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 56; info.bottomMargin = 56; info.leftMargin = 56; info.rightMargin = 56
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = dst
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textStorage?.setAttributedString(text)
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        if let lm = view.layoutManager, let tc = view.textContainer {
            lm.ensureLayout(for: tc)
            let h = lm.usedRect(for: tc).height + 20
            view.setFrameSize(NSSize(width: width, height: max(h, 100)))
        }
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        guard op.run(), FileManager.default.fileExists(atPath: dst.path) else { return nil }
        return (dst, fileSize(dst), .pdf)
    }

    static func fileSize(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    // MARK: Fax eFax (.efx)

    /// Intestazione dei fax eFax: dc fe 88 bd (poi circa 2 KB di dati propri e i JPEG delle pagine).
    static let efxMagic: [UInt8] = [0xDC, 0xFE, 0x88, 0xBD]

    /// Scansioni PaperMaster Pro: intestazione «DC FE …» con il nome del programma nei primi byte
    /// (a 0x16 in alcune versioni, a 0x1A in altre, es. «03 Coni 10 2005-10.03»).
    static func isPaperMaster(_ b: [UInt8]) -> Bool {
        guard b.count >= 20, b[0] == 0xDC, b[1] == 0xFE else { return false }
        // Il nome del programma può stare a 0x16 o a 0x1A, oppure mancare: l'intestazione fissa
        // «FF FF DC 00 00 00 FF FF FF FF 00 00» a 0x08 c'è sempre.
        let tag = Array("PaperMaster".utf8), head = Array(b.prefix(64))
        if (0...(head.count - tag.count)).contains(where: { Array(head[$0..<($0 + tag.count)]) == tag }) { return true }
        return Array(b[8..<20]) == [0xFF, 0xFF, 0xDC, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00]
    }

    /// Contenitore di fax o scansioni con JPEG dentro (eFax o PaperMaster), dai primi 64 byte.
    static func isFaxContainer(_ b: [UInt8]) -> Bool {
        (b.count >= 4 && Array(b[0..<4]) == efxMagic) || isPaperMaster(b)
    }

    /// Le pagine JPEG contenute in un .efx (o .jfx). nil = non è un fax eFax o non contiene immagini leggibili.
    /// Tutte le JPEG contenute nel fax, nell'ordine: possono essere pagine intere o strisce di una pagina.
    static func efxStrips(_ u: URL) -> [Data]? {
        let ext = Renamer.realExt(u)
        guard isFaxContainer(firstBytes(u, 64)) || ext == "efx" || ext == "jfx" else { return nil }
        guard fileSize(u) < 300_000_000, let data = try? Data(contentsOf: u, options: .mappedIfSafe) else { return nil }
        let pages = embeddedJPEGs([UInt8](data)).compactMap { r -> Data? in
            let d = data.subdata(in: r)
            guard let src = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(src) > 0,
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  (p[kCGImagePropertyPixelWidth] as? Int ?? 0) > 16 else { return nil }
            return d
        }
        return pages.isEmpty ? nil : pages
    }

    struct Strip { let data: Data; let img: CGImage; let w: Double; let h: Double }   // misure in punti; data vuoto = non JPEG (JBIG)

    static func strip(_ d: Data) -> Strip? {
        guard let provider = CGDataProvider(data: d as CFData),
              let img = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let p = CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any] ?? [:]
        // Risoluzione assente o finta (JFIF «1:1», come nelle scansioni PaperMaster): si tratta come 72 e poi si porta ad A4.
        func dpi(_ v: Double?) -> Double? { v.flatMap { $0 >= 50 ? $0 : nil } }
        let dx = dpi(p[kCGImagePropertyDPIWidth] as? Double) ?? 72
        let dy = dpi(p[kCGImagePropertyDPIHeight] as? Double) ?? dx
        return Strip(data: d, img: img, w: Double(img.width) * 72 / dx, h: Double(img.height) * 72 / dy)
    }

    /// Le pagine del fax: eFax spesso salva una pagina come tante strisce JPEG una sotto l'altra.
    /// Le strisce larghe uguali si impilano finché la pagina arriva a misura A4 (altezza ≈ 1,41 × larghezza).
    static func efxPages(_ u: URL) -> [[Strip]]? {
        let strips: [Strip]
        if let datas = efxStrips(u) { strips = datas.compactMap(strip) }
        else if let j = jbigStrips(u) { strips = j }
        else { return nil }
        var pages: [[Strip]] = [], cur: [Strip] = [], curH = 0.0
        for st in strips {
            if let first = cur.first {
                let W = first.w
                let full = st.h / st.w >= 0.9                      // già una pagina intera
                if abs(st.w - W) > 2 || full || curH >= W * 1.38 || curH + st.h > W * 1.6 {
                    pages.append(cur); cur = []; curH = 0
                }
            }
            cur.append(st); curH += st.h
        }
        if !cur.isEmpty { pages.append(cur) }
        return pages.isEmpty ? nil : pages
    }

    /// Scansioni PaperMaster senza JPEG: le strisce sono in JBIG, il formato in bianco e nero dei fax
    /// (es. «IF Variazione punteggio 2005-08.efx»). Le strisce non hanno risoluzione: la pagina si porta ad A4.
    static func jbigStrips(_ u: URL) -> [Strip]? {
        guard isFaxContainer(firstBytes(u, 64)), fileSize(u) < 50_000_000,
              let data = try? Data(contentsOf: u, options: .mappedIfSafe) else { return nil }
        let imgs = JBIG.images(in: [UInt8](data))
        guard !imgs.isEmpty else { return nil }
        return imgs.map { Strip(data: Data(), img: $0, w: Double($0.width), h: Double($0.height)) }
    }

    /// Una pagina ricomposta come immagine (per l'OCR).
    static func efxPageImage(_ page: [Strip]) -> CGImage? {
        guard let first = page.first else { return nil }
        if page.count == 1 { return first.img }
        let w = first.img.width, h = page.reduce(0) { $0 + $1.img.height }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var y = h
        for st in page { y -= st.img.height; ctx.draw(st.img, in: CGRect(x: 0, y: y, width: st.img.width, height: st.img.height)) }
        return ctx.makeImage()
    }

    /// I JPEG «di primo livello» dentro un blocco di byte: si seguono i segmenti del JPEG (così le miniature
    /// dentro i dati EXIF non contano come pagine) fino alla sua fine (FF D9).
    static func embeddedJPEGs(_ d: [UInt8]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        let n = d.count
        var i = 0
        while i + 3 < n {
            guard d[i] == 0xFF, d[i + 1] == 0xD8, d[i + 2] == 0xFF else { i += 1; continue }
            if let end = jpegEnd(d, from: i) {
                out.append(i..<end)
                i = end
            } else {
                // Struttura insolita: dall'inizio fino all'ultimo FF D9 del file.
                var k = n - 2
                while k > i && !(d[k] == 0xFF && d[k + 1] == 0xD9) { k -= 1 }
                if k > i { out.append(i..<(k + 2)) }
                break
            }
        }
        return out
    }

    private static func jpegEnd(_ d: [UInt8], from start: Int) -> Int? {
        let n = d.count
        var j = start + 2
        while j + 1 < n {
            guard d[j] == 0xFF else { return nil }
            let m = d[j + 1]
            if m == 0xFF { j += 1; continue }
            if m == 0xD9 { return j + 2 }
            if (0xD0...0xD7).contains(m) || m == 0x01 { j += 2; continue }
            guard j + 3 < n else { return nil }
            let len = Int(d[j + 2]) << 8 | Int(d[j + 3])
            guard len >= 2 else { return nil }
            if m == 0xDA {
                // Dati compressi: finiscono al primo marcatore vero (FF seguito da qualcosa che non è 00 o RSTn).
                var k = j + 2 + len
                while k + 1 < n {
                    if d[k] == 0xFF, d[k + 1] != 0x00, !(0xD0...0xD7).contains(d[k + 1]), d[k + 1] != 0xFF { break }
                    k += 1
                }
                j = k
                continue
            }
            j += 2 + len
        }
        return nil
    }

    /// Più pagine JPEG in un PDF, senza ricomprimerle. Senza risoluzione indicata, la pagina è larga come un A4.
    /// Ogni pagina del fax diventa una pagina del PDF; le strisce si mettono una sotto l'altra, senza ricomprimerle.
    static func writePDF(efxPages pages: [[Strip]], to dst: URL) -> Bool {
        guard let ctx = CGContext(dst as CFURL, mediaBox: nil, nil) else { return false }
        var count = 0
        for page in pages {
            guard let first = page.first else { continue }
            // Senza risoluzione scritta nel file si porta la larghezza ad A4.
            let k = first.w == Double(first.img.width) ? 595 / first.w : 1
            let W = first.w * k, H = page.reduce(0) { $0 + $1.h } * k
            var box = CGRect(x: 0, y: 0, width: W, height: H)
            ctx.beginPage(mediaBox: &box)
            var y = H
            for st in page { y -= st.h * k; ctx.draw(st.img, in: CGRect(x: 0, y: y, width: st.w * k, height: st.h * k)) }
            ctx.endPage()
            count += 1
        }
        ctx.closePDF()
        return count > 0
    }

    static func writeJPEG(_ src: CGImageSource, to dst: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        var props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        props[kCGImageDestinationLossyCompressionQuality] = 0.85
        CGImageDestinationAddImageFromSource(dest, src, 0, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Ogni pagina dell'immagine diventa una pagina del PDF, alla sua misura reale (risoluzione orizzontale e verticale, come nei fax).
    static func writePDF(_ src: CGImageSource, to dst: URL) -> Bool {
        guard let ctx = CGContext(dst as CFURL, mediaBox: nil, nil) else { return false }
        var pages = 0
        for i in 0..<CGImageSourceGetCount(src) {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
            let dpiX = max(36, (p[kCGImagePropertyDPIWidth] as? Double) ?? 72)
            let dpiY = max(36, (p[kCGImagePropertyDPIHeight] as? Double) ?? dpiX)
            var box = CGRect(x: 0, y: 0, width: Double(img.width) * 72 / dpiX, height: Double(img.height) * 72 / dpiY)
            ctx.beginPage(mediaBox: &box)
            ctx.interpolationQuality = .high
            ctx.draw(img, in: box)
            ctx.endPage()
            pages += 1
        }
        ctx.closePDF()
        return pages > 0
    }

    // MARK: Conversione vera

    /// Mette il file nuovo accanto all'originale (stesso nome o `newBase`, nuova estensione) e l'originale nel Cestino.
    static func apply(_ item: Item, newBase: String? = nil, operationID: UUID) -> (LogEntry?, String?) {
        let fm = FileManager.default
        guard let tmp = item.tmp, let target = item.target, fm.fileExists(atPath: tmp.path) else {
            return (nil, "La prova di conversione non c'è più: rifai la ricerca.")
        }
        guard fm.fileExists(atPath: item.url.path) else { return (nil, "Il file non c'è più") }
        let dir = item.url.deletingLastPathComponent()
        let base = newBase ?? Renamer.stem(item.url)
        let ext = target.ext
        let dest = Organizer.uniqueDestination(dir, name: base + "." + ext)
        let original = (try? fm.attributesOfItem(atPath: item.url.path)) ?? [:]
        do {
            let ready = try ExternalDisk.stage(tmp, in: dir)
            defer { if ready != tmp { try? fm.removeItem(at: ready) } }   // solo se non è stato messo al suo posto
            try fm.moveItem(at: ready, to: dest)
        } catch {
            return (nil, "Non riesco a salvare il file convertito: \(error.localizedDescription)")
        }
        Compressor.copyAttributes(from: item.url, to: dest, original: original)
        let res = Cleaner.run([CleanupItem(url: item.url, size: item.size, category: .converted,
                                           reason: "Convertito in \(target.rawValue)")], operationID: operationID, progress: { _, _ in })
        guard var e = res.moved.first else {
            try? fm.removeItem(at: dest)   // è il file appena creato dall'app
            return (nil, res.failed.first?.reason ?? "Spostamento nel Cestino non riuscito")
        }
        e.replacementPath = dest.path
        e.newSize = fileSize(dest)
        return (e, nil)
    }
}

// MARK: Modello

final class ConvertModel: ObservableObject {
    @Published var root: URL = OrgFolder.documents.url
    @Published var recursive = true
    @Published var items: [Converter.Item] = []
    @Published var busy = false
    @Published var progress = ""
    @Published var message: String?
    @Published var searched = false
    @Published var tooMany = false
    @Published var skippedCloud = 0
    @Published var confirm = false
    /// File trascinati: si guardano solo questi (nil = tutta la cartella).
    @Published var picked: [URL]?
    /// I nomi dei file convertiti, se non tengono quello originale.
    let names = OutputNames(section: .convert)

    init() { names.willChange = { [weak self] in self?.objectWillChange.send() } }

    private func syncNames() {
        names.choose(chosen.compactMap { it in it.target.map { OutputNames.Source(url: it.url, ext: $0.ext) } })
    }

    var chosen: [Converter.Item] { items.filter { $0.include && $0.ready } }
    var saving: Int64 { chosen.reduce(0) { $0 + $1.saving } }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Cerca qui"
        panel.message = "Scegli la cartella in cui cercare i file da convertire."
        panel.directoryURL = root
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL else { return }
        if let why = Renamer.refusal(forRoot: url) { message = why; return }
        root = url
        picked = nil
        items = []; searched = false; message = nil
    }

    /// Arrivano file o cartelle trascinati: cerca subito lì.
    @MainActor
    func use(_ urls: [URL]) {
        guard !busy else { return }
        let (folders, files) = FileDrop.split(urls)
        if folders.count == 1 && files.isEmpty {
            if let why = Renamer.refusal(forRoot: folders[0]) { message = why; return }
            root = folders[0]
            picked = nil
        } else if !files.isEmpty && folders.isEmpty {
            picked = files
            root = FileDrop.commonParent(files) ?? files[0].deletingLastPathComponent()
        } else {
            message = "Trascina una sola cartella, oppure solo dei file."
            return
        }
        items = []; searched = false; message = nil
        search()
    }

    func search() {
        busy = true
        message = nil
        progress = "Cerco i formati vecchi…"
        clearWork()
        names.clear()
        let root = root, recursive = recursive, only = picked
        Task.detached(priority: .userInitiated) { [weak self] in
            var found = only.map { Converter.find(files: $0) } ?? Converter.find(in: root, recursive: recursive)
            // Prova di conversione delle immagini (in un file temporaneo), così si vede il peso vero.
            for i in found.items.indices where found.items[i].target != nil && !Converter.docExts.contains(found.items[i].ext) {
                let text = "Provo \(i + 1) di \(found.items.count) · \(found.items[i].url.lastPathComponent)"
                await MainActor.run { [weak self] in self?.progress = text }
                if let r = Converter.prepare(found.items[i]) {
                    found.items[i].tmp = r.0; found.items[i].newSize = r.1; found.items[i].target = r.2
                } else {
                    found.items[i].target = nil
                    found.items[i].why = "macOS non riesce a leggerlo bene: lo lascio com'è."
                }
            }
            let result = found
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.items = result.items
                self.tooMany = result.tooMany
                self.skippedCloud = result.skipped
                ReadIssues.shared.publish()
                self.prepareDocuments()
            }
        }
    }

    /// I documenti si impaginano sul thread principale, uno alla volta, lasciando respirare l'interfaccia.
    @MainActor
    private func prepareDocuments() {
        Task { @MainActor in
            let docs = items.indices.filter { items[$0].target != nil && items[$0].tmp == nil }
            for (k, i) in docs.enumerated() {
                progress = "Impagino \(k + 1) di \(docs.count) · \(items[i].url.lastPathComponent)"
                await Task.yield()
                if let r = Converter.prepareDocument(items[i]) {
                    items[i].tmp = r.0; items[i].newSize = r.1; items[i].target = r.2
                } else {
                    items[i].target = nil
                    items[i].why = "Non riesco a leggere il documento: lo lascio com'è."
                }
            }
            for i in items.indices where (items[i].newSize ?? 0) >= items[i].size && items[i].ready && items[i].what != "PDF con un'altra estensione" {
                // Non conviene: il convertito pesa di più. Resta proposto solo se l'originale è un formato chiuso o vecchio.
                if !Converter.legacyExts.contains(items[i].ext) && !Converter.docExts.contains(items[i].ext) { items[i].include = false }
            }
            busy = false
            progress = ""
            searched = true
            syncNames()
        }
    }

    func setInclude(ids: [Int], _ on: Bool) {
        for i in items.indices where ids.contains(items[i].id) && items[i].ready { items[i].include = on }
        syncNames()
    }

    func apply(into app: AppModel) {
        let list = chosen
        guard !list.isEmpty, !names.preparing else { return }
        busy = true
        let given = names.names
        let opID = UUID()
        Task.detached(priority: .userInitiated) { [weak self] in
            var done: [LogEntry] = []
            var failed: [(String, String)] = []
            for (k, it) in list.enumerated() {
                let text = "Converto \(k + 1) di \(list.count) · \(it.url.lastPathComponent)"
                await MainActor.run { [weak self] in self?.progress = text }
                let (e, err) = Converter.apply(it, newBase: given[it.url], operationID: opID)
                if let e { done.append(e) } else { failed.append((it.url.lastPathComponent, err ?? "")) }
            }
            let entries = done
            let bad = failed
            await MainActor.run { [weak self] in
                app.log.append(contentsOf: entries)
                CleanupLog.save(app.log)
                guard let self else { return }
                let saved = list.filter { it in entries.contains { $0.originalPath == it.url.path } }.reduce(Int64(0)) { $0 + $1.saving }
                self.items.removeAll { it in entries.contains { $0.originalPath == it.url.path } }
                self.busy = false
                self.syncNames()
                self.progress = ""
                var text = "Convertiti \(Fmt.number(entries.count)) file, risparmiati \(Fmt.bytes(saved)). Gli originali sono nel Cestino: per annullare, «Cronologia e ripristino»."
                if !bad.isEmpty { text += " \(bad.count) non convertiti (es. \(bad[0].0): \(bad[0].1))." }
                self.message = text
            }
        }
    }

    func clearWork() {
        try? FileManager.default.removeItem(at: Converter.workDir)
    }
}

// MARK: Vista

struct ConvertView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var conv: ConvertModel
    @State private var kinds: Set<FileKind> = []

    private var finished: Bool { conv.message?.hasPrefix("Convertiti") == true }

    var body: some View {
        VStack(spacing: 0) {
            LazyList {
                if !conv.busy && !finished && conv.searched && !conv.items.isEmpty {
                    results
                } else {
                    StepColumn { step }
                        .motion(value: conv.busy)
                }
            }
            if !conv.busy && !finished && conv.searched && !conv.chosen.isEmpty { bottomBar.transition(.bar) }
        }
        .motion(value: conv.chosen.isEmpty)
        .asksNames(.convert, busy: conv.busy)
        .alert("Convertire \(Fmt.number(conv.chosen.count)) file?", isPresented: $conv.confirm) {
            Button("Annulla", role: .cancel) {}
            Button("Converti") { conv.apply(into: model) }
        } message: {
            Text("Accanto a ogni file nasce la versione JPEG o PDF\(conv.names.names.isEmpty ? " con lo stesso nome" : ", con il nome nuovo che vedi nell'elenco"). Gli originali vanno nel Cestino: si ripristinano da «Cronologia e ripristino». Risparmio: \(Fmt.bytes(conv.saving)).")
        }
    }

    /// Il passo di adesso, quando non c'è un elenco da guardare.
    @ViewBuilder private var step: some View {
        let item = SidebarItem.convert
        if conv.busy {
            StepHero(.working(item.icon, nil), item.color, "Un momento", "Lascia aperto Neatnik, intanto puoi usare il Mac.") {
                Text(conv.progress).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
        } else if finished {
            StepHero(.done, .green, "Fatto", conv.message ?? "") {
                BigButton(conv.items.isEmpty ? "Bene" : "Vedi gli altri file") {
                    Motion.run { if conv.items.isEmpty { conv.searched = false }; conv.message = nil }
                }
            }
        } else if conv.searched {
            StepHero(.done, .green, "Nessun formato vecchio", "Qui i file si aprono già tutti senza problemi.") {
                Button("Cerca in un'altra cartella…") { conv.chooseFolder() }.controlSize(.large)
            }
            cloudNotes
        } else {
            StepHero(.icon(item.icon), item.color, "Rendi leggibili i file vecchi", "Fax, TIFF, BMP e documenti Word di una volta diventano JPEG o PDF, più leggeri.") {
                place
                BigButton("Cerca i file") { conv.search() }
                Text("Prima vedi l'elenco: non cambia ancora niente.").font(.caption).foregroundStyle(.secondary)
            }
            DropTip(item: .convert)
            if let m = conv.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
            options
        }
    }

    /// La cartella scelta, con «Cambia» accanto.
    private var place: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
            Text(conv.picked.map { $0.count == 1 ? $0[0].lastPathComponent : "\(Fmt.number($0.count)) file trascinati" } ?? (conv.root.path.hasPrefix("/Volumes/") ? Fmt.shortPath(conv.root) : FileManager.default.displayName(atPath: conv.root.path)))
                .help(Fmt.shortPath(conv.root))
                .font(.callout.bold()).lineLimit(1).truncationMode(.head)
            if conv.picked != nil {
                Button("Togli") { conv.picked = nil; conv.items = []; conv.searched = false }.buttonStyle(.link).help("Torna alla cartella intera")
            }
            Button("Cambia…") { conv.chooseFolder() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private var options: some View {
        Fold("Opzioni e come funziona", icon: "slider.horizontal.3") {
            if conv.picked == nil { Toggle("Cerca anche nelle sottocartelle", isOn: $conv.recursive) }
            SectionNameBar(section: .convert, keepsNames: NamingPrefs.shared.names(.convert).originale,
                           busy: conv.busy, preparing: conv.names.preparing)
            Text("Il tipo si riconosce dal contenuto: JPEG per le foto, PDF per fax, scansioni e documenti. L'originale va nel Cestino e si ripristina da «Cronologia e ripristino».")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 380, alignment: .leading)
        }
    }

    @ViewBuilder private var cloudNotes: some View {
        if conv.skippedCloud > 0 {
            Text("\(Fmt.count(conv.skippedCloud, "file è solo", "file sono solo")) su iCloud: scaricali per poterli convertire.").font(.caption).foregroundStyle(.secondary)
        }
        if conv.tooMany {
            Text("Ci sono più di \(Fmt.number(Converter.maxFiles)) file: ne mostro solo una parte. Scegli una cartella più piccola.").font(.caption).foregroundStyle(.orange)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            Text("\(Fmt.number(conv.chosen.count)) file · risparmi \(Fmt.bytes(conv.saving))")
                .font(.headline).monospacedDigit().rolling(conv.chosen.count)
            Spacer()
            Button {
                conv.confirm = true
            } label: {
                Label("Converti…", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .disabled(conv.names.preparing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var results: some View {
        let shown = conv.items.filter { FileKind.matches($0.url, kinds) }
        VStack(alignment: .leading, spacing: 10) {
            StepTitle(.convert, "\(Fmt.number(conv.items.count)) file vecchi trovati", "L'occhio mostra come vengono. Togli la spunta a quelli da lasciare.") {
                Button("Ricomincia") { Motion.run { conv.items = []; conv.searched = false; conv.message = nil } }
            }
            if let m = conv.message { InfoBox(icon: "info.circle", text: m, tint: .orange) }
            options
            KindFilterBar(chosen: $kinds, urls: conv.items.map(\.url), visible: shown.map { $0.tmp ?? $0.url })
            cloudNotes
        }
        .padding(.bottom, 6)

        let groups = Dictionary(grouping: shown, by: \.ext).sorted { $0.key < $1.key }
        ForEach(groups, id: \.key) { g in
            groupHeader(g.key, g.value)
            ForEach(g.value) { it in
                row(it)
                RowDivider()
            }
        }
    }

    private func groupHeader(_ ext: String, _ list: [Converter.Item]) -> some View {
        let ready = list.filter(\.ready)
        let on = ready.filter(\.include)
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { !ready.isEmpty && on.count == ready.count },
                                     set: { v in conv.setInclude(ids: ready.map(\.id), v) }))
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(ready.isEmpty || conv.busy)
            Text(ext.isEmpty ? "Senza estensione" : ".\(ext)").font(.headline)
            Text("\(Fmt.number(list.count)) file · \(ready.count) convertibili").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private func row(_ it: Converter.Item) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { it.include && it.ready }, set: { conv.setInclude(ids: [it.id], $0) }))
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(!it.ready || conv.busy)
            FileIcon(url: it.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                if let t = it.target, it.ready {
                    if let n = conv.names.names[it.url] { NewNameLine(name: n + "." + t.ext) }
                    Text("\(it.what) → \(t.rawValue)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(it.why.isEmpty ? it.what : "\(it.what) · \(it.why)").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let n = it.newSize, it.ready {
                Text("\(Fmt.bytes(it.size)) → \(Fmt.bytes(n))")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(n < it.size ? Color.green : Color.secondary)
            } else {
                Text(Fmt.bytes(it.size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            PreviewButton(url: it.tmp ?? it.url)
            RevealButton(url: it.url)
        }
        .padding(.vertical, 3)
        .opacity(it.ready ? 1 : 0.7)
    }
}
