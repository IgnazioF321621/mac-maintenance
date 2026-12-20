import Foundation

struct ZipEntry {
    let name: String
    /// Dimensione dentro l'archivio (compressa).
    let size: Int64
    let encrypted: Bool
}

/// Legge solo l'indice di un archivio zip (pptx, docx, key…), senza estrarre nulla.
enum ZipReader {
    static func entries(_ url: URL) -> [ZipEntry]? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let fileSize = try? h.seekToEnd(), fileSize > 22 else { return nil }
        let tailLen = min(fileSize, 70_000)
        guard (try? h.seek(toOffset: fileSize - tailLen)) != nil,
              let tail = try? h.read(upToCount: Int(tailLen)), tail.count == Int(tailLen) else { return nil }
        let t = [UInt8](tail)
        // Fine della directory centrale (firma 50 4B 05 06), cercata dal fondo.
        var eocd = -1
        var i = t.count - 22
        while i >= 0 {
            if t[i] == 0x50 && t[i + 1] == 0x4B && t[i + 2] == 0x05 && t[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        var count = UInt64(u16(t, eocd + 10))
        var cdSize = UInt64(u32(t, eocd + 12))
        var cdOffset = UInt64(u32(t, eocd + 16))
        // Zip64: i valori veri stanno nel record zip64.
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF || cdSize == 0xFFFF_FFFF {
            let loc = eocd - 20
            guard loc >= 0, t[loc] == 0x50, t[loc + 1] == 0x4B, t[loc + 2] == 0x06, t[loc + 3] == 0x07 else { return nil }
            let z64 = u64(t, loc + 8)
            guard (try? h.seek(toOffset: z64)) != nil, let rec = try? h.read(upToCount: 56), rec.count == 56 else { return nil }
            let r = [UInt8](rec)
            guard r[0] == 0x50, r[1] == 0x4B, r[2] == 0x06, r[3] == 0x06 else { return nil }
            count = u64(r, 32)
            cdSize = u64(r, 40)
            cdOffset = u64(r, 48)
        }
        guard cdSize < 200_000_000, cdOffset + cdSize <= fileSize,
              (try? h.seek(toOffset: cdOffset)) != nil,
              let cdData = try? h.read(upToCount: Int(cdSize)), cdData.count == Int(cdSize) else { return nil }
        let cd = [UInt8](cdData)
        var out: [ZipEntry] = []
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, cd[p] == 0x50, cd[p + 1] == 0x4B, cd[p + 2] == 0x01, cd[p + 3] == 0x02 else { return nil }
            let flags = u16(cd, p + 8)
            var csize = UInt64(u32(cd, p + 20))
            let usize = UInt64(u32(cd, p + 24))
            let nameLen = Int(u16(cd, p + 28)), extraLen = Int(u16(cd, p + 30)), commentLen = Int(u16(cd, p + 32))
            guard p + 46 + nameLen + extraLen + commentLen <= cd.count else { return nil }
            let name = String(decoding: cd[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            if csize == 0xFFFF_FFFF {
                // Dimensione nel campo extra zip64 (0x0001): prima quella non compressa, poi la compressa.
                var e = p + 46 + nameLen
                let end = e + extraLen
                while e + 4 <= end {
                    let id = u16(cd, e), len = Int(u16(cd, e + 2))
                    if id == 1 {
                        var q = e + 4
                        if usize == 0xFFFF_FFFF { q += 8 }
                        if q + 8 <= e + 4 + len { csize = u64(cd, q) }
                        break
                    }
                    e += 4 + len
                }
            }
            if !name.hasSuffix("/") {
                out.append(ZipEntry(name: name, size: Int64(csize), encrypted: flags & 1 != 0))
            }
            p += 46 + nameLen + extraLen + commentLen
        }
        return out
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
    private static func u64(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(u32(b, i)) | UInt64(u32(b, i + 4)) << 32 }
}
