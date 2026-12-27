import Foundation
import SQLite3

/// Legge l'elenco delle mail dall'indice di Mail, SEMPRE da una copia temporanea: i file di Mail non si toccano mai.
/// Apple non documenta questo indice, quindi le colonne si controllano prima di usarle.
enum MailIndex {
    struct Failure: Error, Equatable {
        let text: String
        /// Vero solo se è macOS a negare la lettura: l'app propone allora i rimedi sui permessi.
        let denied: Bool
        init(_ t: String, denied: Bool = false) { text = t; self.denied = denied }
    }

    struct Content {
        var messages: [MailMsg] = []
        var boxes: [MailBox] = []
        /// Mail in caselle «Sul mio Mac» o non riconosciute: non si riordinano.
        var skipped = 0
        /// Lavori che Mail non ha ancora mandato al server. nil = questa versione non lo dice.
        var pending: Int?
    }

    static var mailFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mail", isDirectory: true)
    }

    /// La cartella V10, V11… più recente che contiene l'indice.
    static func indexURL(in folder: URL = mailFolder) throws -> URL {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path) } catch { throw failure(opening: error) }
        let versions = names.compactMap { n -> Int? in n.hasPrefix("V") ? Int(n.dropFirst()) : nil }.sorted(by: >)
        for v in versions {
            let u = folder.appendingPathComponent("V\(v)/MailData/Envelope Index")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        // «fileExists» risponde no anche quando la lettura è negata: si chiede il motivo vero.
        if let v = versions.first {
            do { _ = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("V\(v)/MailData").path) } catch {
                throw failure(opening: error)
            }
            throw Failure("Ho aperto la cartella di Mail (V\(v)), ma dentro non c'è l'indice della posta che conosco.")
        }
        throw Failure("Ho aperto la cartella di Mail, ma non contiene posta. Apri l'app Mail, aspetta che scarichi le mail e riprova.")
    }

    /// Dice perché la posta non si apre: permesso negato, cartella che non c'è o altro errore, con il codice di macOS.
    static func failure(opening error: Error) -> Failure {
        let e = error as NSError
        let posix = e.domain == NSPOSIXErrorDomain ? e : e.userInfo[NSUnderlyingErrorKey] as? NSError
        let code = "codice \(e.code)" + (posix.map { $0 === e ? "" : "/\($0.code)" } ?? "")
        let cocoa = e.domain == NSCocoaErrorDomain ? e.code : 0
        let unix = posix.map { Int32($0.code) } ?? 0
        if cocoa == CocoaError.fileReadNoPermission.rawValue || unix == EPERM || unix == EACCES {
            return Failure("macOS non permette a Neatnik di leggere la cartella della posta (\(code)).", denied: true)
        }
        if cocoa == CocoaError.fileReadNoSuchFile.rawValue || cocoa == CocoaError.fileNoSuchFile.rawValue || unix == ENOENT {
            return Failure("Su questo Mac non trovo la cartella dell'app Mail (\(code)). Il permesso non c'entra.")
        }
        return Failure("Non riesco ad aprire la cartella della posta (\(code)): \(e.localizedDescription)")
    }

    static func read(from url: URL? = nil) throws -> Content {
        let source = try url ?? indexURL()
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("neatnik-posta-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // La copia contiene mittenti e oggetti: si cancella appena letta.
        defer { try? fm.removeItem(at: tmp) }
        var last = Failure("Non riesco a leggere l'indice di Mail.")
        // Mail può scrivere proprio durante la copia: in quel caso si riprova.
        for attempt in 0..<3 {
            let copy = tmp.appendingPathComponent("indice-\(attempt)")
            do {
                try fm.copyItem(at: source, to: copy)
                let wal = URL(fileURLWithPath: source.path + "-wal")
                if fm.fileExists(atPath: wal.path) { try fm.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal")) }
                return try load(copy)
            } catch let f as Failure { last = f } catch {
                let f = failure(opening: error)
                if f.denied { throw f }
                last = Failure("Non riesco a copiare l'indice di Mail: \(error.localizedDescription)")
            }
        }
        throw last
    }

    // MARK: Lettura della copia

    private static func rows(_ db: OpaquePointer, _ sql: String, _ each: (OpaquePointer) -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            throw Failure("L'indice di Mail è diverso da quello che conosco (\(String(cString: sqlite3_errmsg(db)))).")
        }
        defer { sqlite3_finalize(st) }
        while true {
            let r = sqlite3_step(st)
            if r == SQLITE_DONE { return }
            guard r == SQLITE_ROW else { throw Failure("L'indice di Mail non si legge bene (\(String(cString: sqlite3_errmsg(db)))).") }
            each(st)
        }
    }

    private static func text(_ st: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(st, i).map { String(cString: $0) } ?? ""
    }

    private static func columns(_ db: OpaquePointer, _ table: String) throws -> Set<String> {
        var out = Set<String>()
        try rows(db, "PRAGMA table_info(\(table))") { out.insert(text($0, 1).lowercased()) }
        return out
    }

    private static func load(_ url: URL) throws -> Content {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            throw Failure("Non riesco ad aprire la copia dell'indice di Mail.")
        }
        defer { sqlite3_close(db) }

        let m = try columns(db, "messages")
        let needed = ["sender", "subject", "date_received", "mailbox", "read", "flagged", "deleted"].filter { !m.contains($0) }
        guard needed.isEmpty, try columns(db, "mailboxes").contains("url"), try columns(db, "addresses").contains("address"),
              try columns(db, "subjects").contains("subject") else {
            throw Failure("L'indice di Mail di questa versione di macOS è diverso da quello che conosco"
                          + (needed.isEmpty ? "." : " (mancano: \(needed.joined(separator: ", ")))."))
        }

        var out = Content()
        var boxes: [Int64: MailBox] = [:]
        try rows(db, "SELECT ROWID, url FROM mailboxes") { st in
            let id = sqlite3_column_int64(st, 0)
            if let b = MailBox.parse(id: id, url: text(st, 1)) { boxes[id] = b }
        }
        out.boxes = boxes.values.sorted { ($0.account, $0.path) < ($1.account, $1.path) }

        // Gmail: la mail sta in «Tutti i messaggi» e le cartelle sono etichette in una tabella a parte.
        var labels: [Int64: [Int64]] = [:]
        let l = try columns(db, "labels")
        if l.contains("message_id") && l.contains("mailbox_id") {
            try rows(db, "SELECT message_id, mailbox_id FROM labels") { st in
                labels[sqlite3_column_int64(st, 0), default: []].append(sqlite3_column_int64(st, 1))
            }
        }

        // Le date possono partire dal 1970 o dal 2001, a seconda della versione.
        var newest: Int64 = 0
        try rows(db, "SELECT MAX(date_received) FROM messages") { newest = sqlite3_column_int64($0, 0) }
        let offset: Double = newest > 0 && newest < 1_200_000_000 ? 978_307_200 : 0

        let prefix = m.contains("subject_prefix") ? "m.subject_prefix" : "''"
        let size = m.contains("size") ? "m.size" : "0"
        let bulk = m.contains("unsubscribe_type") ? "m.unsubscribe_type" : "0"
        let sent = m.contains("date_sent") ? "m.date_sent" : "0"
        let code = m.contains("message_id") ? "m.message_id" : "0"
        let comment = try columns(db, "addresses").contains("comment") ? "a.comment" : "''"
        let sql = """
        SELECT m.ROWID, m.mailbox, a.address, \(comment), \(prefix), s.subject, m.date_received, \(size), m.read, m.flagged, \(bulk), \(sent), \(code)
        FROM messages m LEFT JOIN addresses a ON a.ROWID = m.sender LEFT JOIN subjects s ON s.ROWID = m.subject
        WHERE m.deleted = 0
        """
        try rows(db, sql) { st in
            let id = sqlite3_column_int64(st, 0)
            let ids = [sqlite3_column_int64(st, 1)] + (labels[id] ?? [])
            // «Importanti» e simili si ignorano, se la mail sta anche altrove.
            let known = ids.compactMap { boxes[$0] }
            let real = known.filter { $0.kind != .view }
            let places = real.isEmpty ? known : real
            // Il posto che conta: Posta in arrivo, poi una tua cartella, poi inviata e simili, infine l'archivio.
            func rank(_ k: MailBoxKind) -> Int { k == .inbox ? 0 : k == .user ? 1 : k == .archive ? 3 : 2 }
            guard let here = places.min(by: { (rank($0.kind), $0.path) < (rank($1.kind), $1.path) }) else { out.skipped += 1; return }
            out.messages.append(MailMsg(
                id: id, account: here.account, box: here.path, kind: here.kind,
                address: text(st, 2).lowercased().trimmingCharacters(in: .whitespaces), name: text(st, 3),
                subject: text(st, 4) + text(st, 5),
                date: Date(timeIntervalSince1970: sqlite3_column_double(st, 6) + offset),
                size: max(0, sqlite3_column_int64(st, 7)), read: sqlite3_column_int64(st, 8) != 0, flagged: sqlite3_column_int64(st, 9) != 0,
                bulk: sqlite3_column_int64(st, 10) != 0, places: Set(places.map(\.path)),
                sent: sqlite3_column_int64(st, 11) > 0 ? Date(timeIntervalSince1970: sqlite3_column_double(st, 11) + offset) : nil,
                code: sqlite3_column_int64(st, 12)))
        }
        // Il codice serve a riconoscere le copie: se è diverso per ogni riga è solo un numero progressivo, e non dice niente.
        if Set(out.messages.map(\.code)).count == out.messages.count { for i in out.messages.indices { out.messages[i].code = 0 } }
        // La coda di Mail. La tabella non è documentata: se manca se ne fa a meno.
        if try !columns(db, "local_message_actions").isEmpty {
            try rows(db, "SELECT COUNT(*) FROM local_message_actions") { out.pending = Int(sqlite3_column_int64($0, 0)) }
        }
        // I destinatari servono solo per la posta inviata. Se la tabella è diversa da quella conosciuta si fa senza: quelle mail restano in «Inviati».
        let r = try columns(db, "recipients")
        if let message = ["message", "message_id"].first(where: r.contains), let address = ["address", "address_id"].first(where: r.contains) {
            let place = Dictionary(out.messages.indices.filter { out.messages[$0].kind == .sent }.map { (out.messages[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
            if !place.isEmpty {
                try rows(db, "SELECT r.\(message), a.address FROM recipients r JOIN addresses a ON a.ROWID = r.\(address) ORDER BY r.ROWID") { st in
                    guard let i = place[sqlite3_column_int64(st, 0)] else { return }
                    let who = text(st, 1).lowercased().trimmingCharacters(in: .whitespaces)
                    if !who.isEmpty && !out.messages[i].to.contains(who) { out.messages[i].to.append(who) }
                }
            }
        }
        return out
    }
}
