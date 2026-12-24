import Foundation
import CoreServices

enum Fmt {
    static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    static func date(_ d: Date?) -> String {
        guard let d else { return "—" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    static func ago(_ d: Date?) -> String {
        guard let d else { return "mai o sconosciuto" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    static func shortPath(_ url: URL) -> String {
        let path = url.path
        let home = Safety.home.path
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        // Dischi esterni: «LaCie/Foto» invece di «/Volumes/LaCie/Foto».
        if path.hasPrefix("/Volumes/") { return String(path.dropFirst("/Volumes/".count)) }
        return path
    }
}

enum Meta {
    /// Data di ultimo utilizzo secondo Spotlight (sola lettura).
    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

struct DiskInfo {
    var total: Int64
    var available: Int64
    var used: Int64 { max(total - available, 0) }

    static func current() -> DiskInfo {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
        return DiskInfo(total: Int64(v?.volumeTotalCapacity ?? 0),
                        available: v?.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}
