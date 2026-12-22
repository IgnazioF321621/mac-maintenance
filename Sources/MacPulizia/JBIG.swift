import Foundation
import CoreGraphics

/// Decodifica JBIG (ITU-T T.82, il bianco e nero dei fax) per le scansioni PaperMaster che non contengono JPEG
/// ma strisce JBIG (es. «IF Variazione punteggio 2005-08.efx»: 4 strisce 2272 × 922/384 pixel).
/// Si gestisce il caso che serve: un solo livello (D = 0), un piano, modello a tre righe, senza predizione
/// tipica né spostamenti del pixel adattivo. Se il file chiede altro, si restituisce nil (meglio nessuna pagina che una sbagliata).
enum JBIG {

    /// Tutte le immagini JBIG trovate dentro un blocco di byte, nell'ordine.
    static func images(in d: [UInt8]) -> [CGImage] {
        var out: [CGImage] = []
        var i = 0
        while i + 20 <= d.count {
            if d[i] == 0, d[i + 1] == 0, d[i + 2] == 1, d[i + 3] == 0, let h = header(d, at: i) {
                if let (img, end) = decode(d, at: i, header: h) {
                    out.append(img); i = end; continue
                }
            }
            i += 1
        }
        return out
    }

    struct Header { let w: Int; let h: Int; let l0: Int; let options: UInt8 }

    /// Intestazione di 20 byte (BIH) plausibile: DL 0, D 0, un piano, misure sensate.
    /// MX è solo il limite degli spostamenti del pixel adattivo: se poi uno spostamento arriva davvero (ATMOVE), ci si ferma.
    static func header(_ d: [UInt8], at i: Int) -> Header? {
        func u32(_ k: Int) -> Int { Int(d[k]) << 24 | Int(d[k + 1]) << 16 | Int(d[k + 2]) << 8 | Int(d[k + 3]) }
        let w = u32(i + 4), h = u32(i + 8), l0 = u32(i + 12)
        let mx = d[i + 16], my = d[i + 17], options = d[i + 19]
        guard (16...20_000).contains(w), (1...60_000).contains(h), (1...60_000).contains(l0),
              mx <= 127, my == 0, d[i + 18] & 0xF0 == 0, options & ~UInt8(0x20) == 0 else { return nil }   // solo VLENGTH (0x20) è ammesso
        return Header(w: w, h: h, l0: l0, options: options)
    }

    // Tabelle del codificatore aritmetico QM (T.82, tabella 24): ampiezza LSZ e stati successivi.
    // In NLPS il bit 0x80 indica lo scambio del simbolo più probabile.
    static let lsz: [UInt16] = [
        0x5a1d, 0x2586, 0x1114, 0x080b, 0x03d8, 0x01da, 0x00e5, 0x006f, 0x0036, 0x001a, 0x000d, 0x0006, 0x0003, 0x0001,
        0x5a7f, 0x3f25, 0x2cf2, 0x207c, 0x17b9, 0x1182, 0x0cef, 0x09a1, 0x072f, 0x055c, 0x0406, 0x0303, 0x0240, 0x01b1,
        0x0144, 0x00f5, 0x00b7, 0x008a, 0x0068, 0x004e, 0x003b, 0x002c, 0x5ae1, 0x484c, 0x3a0d, 0x2ef1, 0x261f, 0x1f33,
        0x19a8, 0x1518, 0x1177, 0x0e74, 0x0bfb, 0x09f8, 0x0861, 0x0706, 0x05cd, 0x04de, 0x040f, 0x0363, 0x02d4, 0x025c,
        0x01f8, 0x01a4, 0x0160, 0x0125, 0x00f6, 0x00cb, 0x00ab, 0x008f, 0x5b12, 0x4d04, 0x412c, 0x37d8, 0x2fe8, 0x293c,
        0x2379, 0x1edf, 0x1aa9, 0x174e, 0x1424, 0x119c, 0x0f6b, 0x0d51, 0x0bb6, 0x0a40, 0x5832, 0x4d1c, 0x438e, 0x3bdd,
        0x34ee, 0x2eae, 0x299a, 0x2516, 0x5570, 0x4ca9, 0x44d9, 0x3e22, 0x3824, 0x32b4, 0x2e17, 0x56a8, 0x4f46, 0x47e5,
        0x41cf, 0x3c3d, 0x375e, 0x5231, 0x4c0f, 0x4639, 0x415e, 0x5627, 0x50e7, 0x4b85, 0x5597, 0x504f, 0x5a10, 0x5522,
        0x59eb]
    static let nmps: [UInt8] = [
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 13, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
        31, 32, 33, 34, 35, 9, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58,
        59, 60, 61, 62, 63, 32, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 48, 81, 82, 83, 84, 85, 86,
        87, 71, 89, 90, 91, 92, 93, 94, 86, 96, 97, 98, 99, 100, 93, 102, 103, 104, 99, 106, 107, 103, 109, 107, 111,
        109, 111]
    static let nlps: [UInt8] = [
        129, 14, 16, 18, 20, 23, 25, 28, 30, 33, 35, 9, 10, 12, 143, 36, 38, 39, 40, 42, 43, 45, 46, 48, 49, 51, 52, 54,
        56, 57, 59, 60, 62, 63, 32, 33, 165, 64, 65, 67, 68, 69, 70, 72, 73, 74, 75, 77, 78, 79, 48, 50, 50, 51, 52, 53,
        54, 55, 56, 57, 58, 59, 61, 61, 193, 80, 81, 82, 83, 84, 86, 87, 87, 72, 72, 74, 74, 75, 77, 77, 208, 88, 89, 90,
        91, 92, 93, 86, 216, 95, 96, 97, 99, 99, 93, 223, 101, 102, 103, 104, 99, 105, 106, 107, 103, 233, 108, 109, 110,
        111, 238, 112, 240]

    /// Decodificatore aritmetico di una striscia (SDE). Dopo la fine dei dati (marcatore FF xx) legge zeri.
    struct Arith {
        let d: [UInt8]; var p: Int
        var c: UInt32 = 0, a: UInt32 = 1, ct = 0, startup = true, atMarker = false

        init(_ d: [UInt8], _ p: Int) { self.d = d; self.p = p }

        mutating func nextByte() -> UInt32 {
            if atMarker || p >= d.count { atMarker = true; return 0 }
            let b = d[p]
            if b == 0xFF {
                if p + 1 < d.count, d[p + 1] == 0 { p += 2; return 0xFF }
                atMarker = true; return 0
            }
            p += 1
            return UInt32(b)
        }

        mutating func decode(_ st: inout [UInt8], _ cx: Int) -> UInt8 {
            while a < 0x8000 || startup {
                if ct <= 8 { c |= nextByte() << UInt32(8 - ct); ct += 8 }
                c <<= 1; a <<= 1; ct -= 1
                if a == 0x10000 { startup = false }
            }
            let ss = st[cx], q = UInt32(JBIG.lsz[Int(ss & 0x7f)])
            a -= q
            let pix: UInt8
            if (c >> 16) < a {
                if a & 0xffff_8000 != 0 { return ss >> 7 }
                if a < q { pix = 1 - (ss >> 7); st[cx] = (ss & 0x80) ^ JBIG.nlps[Int(ss & 0x7f)] }
                else { pix = ss >> 7; st[cx] = (ss & 0x80) | JBIG.nmps[Int(ss & 0x7f)] }
            } else {
                c -= a << 16
                if a < q { pix = ss >> 7; st[cx] = (ss & 0x80) | JBIG.nmps[Int(ss & 0x7f)] }
                else { pix = 1 - (ss >> 7); st[cx] = (ss & 0x80) ^ JBIG.nlps[Int(ss & 0x7f)] }
                a = q
            }
            return pix
        }
    }

    /// Decodifica un'immagine che inizia a `i`; restituisce l'immagine e dove finisce.
    static func decode(_ d: [UInt8], at i: Int, header hd: Header) -> (CGImage, Int)? {
        let w = hd.w, pad = 2, stride = w + 2 * pad
        var h = hd.h
        guard w * h <= 200_000_000 else { return nil }
        var px = [UInt8](repeating: 0, count: (h + 2) * stride)   // 1 = nero; due righe vuote sopra
        var st = [UInt8](repeating: 0, count: 1024)
        var pos = i + 20, y = 0
        while y < h {
            var ar = Arith(d, pos)
            let last = min(y + hd.l0, h)
            px.withUnsafeMutableBufferPointer { b in
                for yy in y..<last {
                    let r = (yy + 2) * stride + pad, r1 = r - stride, r2 = r1 - stride
                    for x in 0..<w {
                        // Modello a tre righe: 3 pixel due righe sopra, 5 nella riga sopra, 2 a sinistra.
                        var cx = Int(b[r2 + x - 1]) << 9 | Int(b[r2 + x]) << 8 | Int(b[r2 + x + 1]) << 7
                        cx |= Int(b[r1 + x - 2]) << 6 | Int(b[r1 + x - 1]) << 5 | Int(b[r1 + x]) << 4
                        cx |= Int(b[r1 + x + 1]) << 3 | Int(b[r1 + x + 2]) << 2
                        cx |= Int(b[r + x - 2]) << 1 | Int(b[r + x - 1])
                        b[r + x] = ar.decode(&st, cx)
                    }
                    // I pixel oltre il bordo destro devono restare bianchi per le righe successive.
                    b[r + w] = 0; b[r + w + 1] = 0
                }
            }
            y = last
            // Fine della striscia: marcatore SDNORM (FF 02) o SDRST (FF 03). Dentro i dati FF è sempre seguito da 00.
            var p = ar.p
            while p + 1 < d.count, !(d[p] == 0xFF && d[p + 1] != 0) { p += d[p] == 0xFF ? 2 : 1 }
            guard p + 1 < d.count else { break }
            // Marcatori fra una striscia e l'altra.
            var k = p
            while k + 1 < d.count, d[k] == 0xFF {
                let m = d[k + 1]
                if m == 0x02 { k += 2; break }
                if m == 0x05, k + 6 <= d.count {          // NEWLEN: altezza vera, scritta alla fine
                    let nh = Int(d[k + 2]) << 24 | Int(d[k + 3]) << 16 | Int(d[k + 4]) << 8 | Int(d[k + 5])
                    if nh >= 1 && nh <= h { h = nh }
                    k += 6; continue
                }
                if m == 0x07, k + 6 <= d.count {          // commento
                    let n = Int(d[k + 2]) << 24 | Int(d[k + 3]) << 16 | Int(d[k + 4]) << 8 | Int(d[k + 5])
                    k += 6 + n; continue
                }
                return nil                                 // SDRST, ABORT, ATMOVE o altro: non gestito
            }
            pos = k
            // Dopo l'ultima striscia può esserci ancora un NEWLEN.
            if y >= h, pos + 6 <= d.count, d[pos] == 0xFF, d[pos + 1] == 0x05 { pos += 6 }
        }
        guard y >= h else { return nil }
        // Immagine a 1 bit: in scala di grigi 1 = bianco, quindi si inverte.
        let rowBytes = (w + 7) / 8
        var bits = [UInt8](repeating: 0xFF, count: rowBytes * h)
        for yy in 0..<h {
            let r = (yy + 2) * stride + pad
            for x in 0..<w where px[r + x] != 0 {
                bits[yy * rowBytes + (x >> 3)] &= ~(0x80 >> UInt8(x & 7))
            }
        }
        guard let provider = CGDataProvider(data: Data(bits) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: rowBytes,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return (img, pos)
    }
}
