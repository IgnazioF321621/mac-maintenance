import Foundation
import SQLite3

/// Prove della sezione Mail su un indice finto: la posta vera non viene mai letta né spostata.
extension SelfTest {
    static func mailTest() {
        func fail(_ m: String) -> Never { print("ERRORE posta: \(m)"); exit(1) }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("neatnik-prova-posta-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let v10 = dir.appendingPathComponent("V10/MailData"), v9 = dir.appendingPathComponent("V9/MailData")
        try? fm.createDirectory(at: v10, withIntermediateDirectories: true)
        try? fm.createDirectory(at: v9, withIntermediateDirectories: true)
        let index = v10.appendingPathComponent("Envelope Index")
        try? Data().write(to: v9.appendingPathComponent("Envelope Index"))

        func make(_ url: URL, _ sql: String) {
            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                fail("indice finto: \(String(cString: sqlite3_errmsg(db)))")
            }
            sqlite3_close(db)
        }
        let old = 1_700_000_000
        make(index, """
        CREATE TABLE mailboxes(url TEXT);
        CREATE TABLE addresses(address TEXT, comment TEXT);
        CREATE TABLE subjects(subject TEXT);
        CREATE TABLE labels(message_id INTEGER, mailbox_id INTEGER);
        CREATE TABLE recipients(message INTEGER, type INTEGER, address INTEGER, position INTEGER);
        INSERT INTO recipients VALUES (4,0,4,0),(4,1,1,1),(1,0,3,0);
        CREATE TABLE messages(sender INTEGER, subject_prefix TEXT, subject INTEGER, date_received INTEGER, mailbox INTEGER,
          size INTEGER, read INTEGER, flagged INTEGER, deleted INTEGER, unsubscribe_type INTEGER);
        INSERT INTO mailboxes VALUES ('imap://AAA/INBOX'),('imap://AAA/Sent%20Messages'),('imap://AAA/4.%20FINANZA%20E%20FISCO/Banche'),
          ('imap://BBB/INBOX'),('imap://BBB/%5BGmail%5D/Tutti%20i%20messaggi'),('imap://BBB/%5BGmail%5D/Posta%20inviata'),('local://CCC/Vecchie');
        INSERT INTO addresses VALUES ('info@enel.it','Enel'),('Offerte@Negozio.it','Negozio'),('me@icloud.com','Io'),('amico@example.com','Amico');
        INSERT INTO subjects VALUES ('La tua bolletta'),('Sconti'),('Ciao'),('Estratto conto');
        INSERT INTO messages VALUES
          (1,'',1,\(old),1,1000,1,0,0,0),(1,'',1,\(old + 5),1,1000,1,1,0,0),(2,'',2,\(old),1,500,0,0,0,7),(3,'Re: ',3,\(old),2,10,1,0,0,0),
          (4,'',3,\(old),1,10,1,0,0,0),(1,'',4,\(old),3,10,1,0,0,0),(1,'',1,\(old),5,2000,1,0,0,0),(3,'',3,\(old),5,10,1,0,0,0),
          (1,'',1,\(old),1,1,1,0,1,0),(1,'',1,\(old),7,1,1,0,0,0),(4,'',1,\(old + 9),5,30,1,0,0,0);
        INSERT INTO labels VALUES (7,4),(8,6);
        """)
        // Ogni causa ha il suo messaggio: solo il permesso negato propone i rimedi sui permessi.
        func why(_ code: Int32) -> MailIndex.Failure { MailIndex.failure(opening: NSError(domain: NSPOSIXErrorDomain, code: Int(code))) }
        let hidden = NSError(domain: NSCocoaErrorDomain, code: 257, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 1)])
        guard why(EPERM).denied, why(EACCES).denied, !why(ENOENT).denied, !why(EIO).denied, why(EIO).text != why(ENOENT).text,
              MailIndex.failure(opening: hidden).denied, MailIndex.failure(opening: hidden).text.contains("257/1") else { fail("causa dell'errore") }
        do { _ = try MailIndex.indexURL(in: dir.appendingPathComponent("manca")); fail("cartella inesistente accettata") }
        catch let f as MailIndex.Failure { if f.denied { fail("cartella inesistente scambiata per permesso") } } catch { fail("\(error)") }
        guard let found = try? MailIndex.indexURL(in: dir), found.path == index.path else { fail("indice più recente") }
        let before = try? Data(contentsOf: index)
        let c: MailIndex.Content
        do { c = try MailIndex.read(from: index) } catch { fail("lettura: \(error)") }
        guard (try? Data(contentsOf: index)) == before, (try? fm.contentsOfDirectory(atPath: v10.path)) == ["Envelope Index"] else { fail("l'indice è stato toccato") }
        guard c.messages.count == 9, c.skipped == 1, c.boxes.count == 6 else { fail("mail lette \(c.messages.count), saltate \(c.skipped)") }
        func msg(_ id: Int64) -> MailMsg { c.messages.first { $0.id == id } ?? { fail("manca la mail \(id)") }() }
        guard msg(4).subject == "Re: Ciao", msg(4).kind == .sent, msg(3).bulk, msg(3).address == "offerte@negozio.it",
              msg(6).box == "4. FINANZA E FISCO/Banche", msg(7).box == "INBOX", msg(7).places.count == 2, msg(8).kind == .sent,
              msg(11).kind == .archive, Int(msg(1).date.timeIntervalSince1970) == old else { fail("campi delle mail") }

        // Date che partono dal 2001.
        let cocoa = dir.appendingPathComponent("cocoa")
        try? fm.copyItem(at: index, to: cocoa)
        make(cocoa, "UPDATE messages SET date_received = date_received - 978307200")
        guard let k = try? MailIndex.read(from: cocoa), Int(k.messages[0].date.timeIntervalSince1970) == old else { fail("date dal 2001") }
        // Un indice diverso si rifiuta con una spiegazione.
        let odd = dir.appendingPathComponent("strano")
        make(odd, "CREATE TABLE messages(x INTEGER); CREATE TABLE mailboxes(url TEXT);")
        do { _ = try MailIndex.read(from: odd); fail("indice sconosciuto accettato") } catch let f as MailIndex.Failure {
            guard f.text.contains("diverso") else { fail("messaggio: \(f.text)") }
        } catch { fail("\(error)") }

        // Cosa si può spostare: non le inviate, le contrassegnate, le mie, le recenti.
        let a = MailAccount(id: "AAA", name: "iCloud", addresses: ["me@icloud.com"]), b = MailAccount(id: "BBB", name: "Gmail", addresses: ["me@icloud.com"])
        let now = Date(timeIntervalSince1970: Double(old) + 40 * 86_400)
        func ids(_ x: MailAccount, _ s: MailScope, _ days: Int) -> [Int64] { MailSorter.movable(c.messages, account: x, scope: s, keepDays: days, now: now).map(\.id).sorted() }
        guard ids(a, .inbox, 30) == [1, 3, 5], ids(a, .inbox, 60) == [], ids(a, .all, 30) == [1, 3, 5, 6],
              ids(b, .inbox, 0) == [7], ids(b, .inboxArchive, 0) == [7, 11] else { fail("mail spostabili") }

        // Piano: le regole vincono sulla proposta dell'app, la più precisa per prima.
        let existing = c.boxes.filter { $0.account == "AAA" && $0.kind == .user }.map(\.path)
        let list = MailSorter.movable(c.messages, account: a, scope: .all, keepDays: 0, now: now)
        func target(_ id: Int64, _ rules: [MailRule], _ tree: MailTree = .numbered) -> String? {
            MailSorter.plan(list, rules: rules, tree: tree, existing: existing).first { $0.messages.contains { $0.id == id } }?.folder
        }
        guard target(1, []) == "4. FINANZA E FISCO/Utenze", target(3, []) == "9. NEWSLETTER", target(5, []) == "",
              target(1, [], .simple) == "Documenti" else { fail("proposta dell'app") }
        let rules = [MailRule(mittente: "@enel.it", cartella: "Casa"), MailRule(mittente: "info@enel.it", oggetto: "BOLLETTA", cartella: "4. finanza e fisco/banche"),
                     MailRule(mittente: "amico@example.com", cartella: "7. PERSONALE/Amici")]
        guard target(1, rules) == "4. FINANZA E FISCO/Banche", target(6, rules) == "Casa", target(5, rules) == "7. PERSONALE/Amici" else { fail("regole") }
        guard target(6, [MailRule(mittente: "@enel.it", cartella: "4. FINANZA E FISCO/Banche")]) == nil else { fail("mail già al suo posto") }
        // Le cartelle che ci sono già: si riusano ovunque stiano, e ciò che è già archiviato non si muove da solo.
        guard target(6, []) == "", target(1, [], .mine) == "" else { fail("mail già archiviata") }
        func with(_ e: [String], _ h: [String: String], _ t: MailTree) -> [Int64: String] {
            var out: [Int64: String] = [:]
            for g in MailSorter.plan(list, rules: [], tree: t, existing: e, habits: h) { for m in g.messages { out[m.id] = g.folder } }
            return out
        }
        guard with(["Casa/utenze"], [:], .numbered)[1] == "Casa/utenze", with(["Casa/utenze"], [:], .mine)[1] == "Casa/utenze",
              with(["A/Utenze", "B/Utenze"], [:], .mine)[1] == "", with(["Casa/utenze"], [:], .mine)[3] == "" else { fail("cartelle esistenti") }
        let habits = MailSorter.habits(c.messages.filter { $0.account == "AAA" })
        guard habits == ["info@enel.it": "4. FINANZA E FISCO/Banche"], with(existing, habits, .mine)[1] == "4. FINANZA E FISCO/Banche" else { fail("abitudini \(habits)") }
        guard !MailRule(mittente: "@enel.it", cartella: "x").matches(address: "info@finto-enel.it", subject: "") else { fail("dominio simile") }
        for bad in ["", "INBOX", "Cestino", "[Gmail]/X", "a/b/c/d", "[Mailbox]", "Unwanted", "../x", "Sent Messages"] {
            if MailSorter.folder(bad) != nil { fail("cartella accettata: «\(bad)»") }
        }
        guard MailSorter.toCreate(["A/B", "4. FINANZA E FISCO/Banche"], existing: ["4. FINANZA E FISCO/Banche", "4. FINANZA E FISCO"]) == ["A", "A/B"] else { fail("cartelle da creare") }

        // Una struttura già fatta (nomi inventati): tre livelli, residui di Gmail, cartelle da unire.
        for (p, k) in [("Archive", MailBoxKind.archive), ("Archive/Generale", .user), ("ARCHIVIO", .user), ("ARCHIVIO/Vecchie", .user), ("0 INBOX", .user), ("0 INBOX/Corso", .user),
                       ("[Gmail]/Importanti", .view), ("[Gmail]Cestino", .view), ("[Mailbox]", .view), ("Unwanted", .junk), ("Trash", .trash), ("Deleted Messages", .trash),
                       ("FINANZA/Pratiche/Pratica 1", .user)] where MailBoxKind.of(path: p) != k { fail("tipo di «\(p)»") }
        func at(_ id: Int64, _ box: String, _ who: String, flagged: Bool = false) -> MailMsg {
            MailMsg(id: id, account: "AAA", box: box, kind: MailBoxKind.of(path: box), address: who, name: "", subject: "x", date: Date(timeIntervalSince1970: Double(old) + Double(id)),
                    size: 1, read: true, flagged: flagged, bulk: false, places: [box])
        }
        let own = [at(1, "PERSONALE/Banca X", "info@bancax.example", flagged: true), at(2, "INBOX", "info@bancax.example"), at(3, "FINANZA/Pratiche/Pratica 1", "x@rate.example"),
                   at(4, "INBOX", "x@rate.example"), at(5, "ARCHIVIO", "z@z.it"), at(6, "PERSONALE/Banca X", "me@icloud.com")]
        let mine = ["PERSONALE/Banca X", "FINANZA", "FINANZA/Pratiche", "FINANZA/Pratiche/Pratica 1", "ARCHIVIO"]
        let join = [MailMerge(da: "PERSONALE/Banca X", a: "FINANZA/Banca X")]
        let can = MailSorter.movable(own, account: a, scope: .inboxArchive, keepDays: 0, merges: join, now: now)
        var went: [Int64: String] = [:]
        for g in MailSorter.plan(can, rules: [], tree: .mine, existing: mine, habits: MailSorter.habits(own), merges: join) { for m in g.messages { went[m.id] = g.folder } }
        guard went == [1: "FINANZA/Banca X", 2: "FINANZA/Banca X", 4: "FINANZA/Pratiche/Pratica 1", 6: "FINANZA/Banca X"] else { fail("struttura già fatta: \(went)") }
        guard MailSorter.reuse("finanza/pratiche/Nuova", existing: mine) == "FINANZA/Pratiche/Nuova", MailSorter.reuse("archivio", existing: ["ARCHIVIO/x"]) == "ARCHIVIO" else { fail("riuso su tre livelli") }

        // Da una casella all'altra: abitudini e cartelle della destinazione, niente doppioni, il resto in «1. INBOX».
        guard MailSorter.reuse("1. INBOX", existing: ["0 INBOX", "X"]) == "0 INBOX", MailSorter.folder("1. INBOX") == "1. INBOX" else { fail("inbox") }
        let g1 = [at(11, "INBOX", "info@bancax.example"), at(12, "INBOX", "chi@boh.it"), at(13, "FINANZA/Banca X", "info@bancax.example")]
        let hub = [at(1, "FINANZA/Banca X", "info@bancax.example"), at(12, "0 INBOX", "chi@boh.it")]
        let keep = MailSorter.movable(g1, account: a, scope: .all, keepDays: 0, already: [g1[1].key], now: now)
        guard keep.map(\.id) == [11, 13], MailSorter.habits(hub) == ["info@bancax.example": "FINANZA/Banca X"] else { fail("doppioni tra caselle") }
        func across(_ ideas: Bool, _ rules: [MailRule]) -> [Int64: String] {
            var out: [Int64: String] = [:]
            for g in MailSorter.plan(Array(g1.prefix(2)), rules: rules, tree: .numbered, existing: ["0 INBOX", "FINANZA/Banca X"], habits: MailSorter.habits(hub),
                                     cross: true, ideas: ideas, rest: MailSorter.tray) { for m in g.messages { out[m.id] = g.folder } }
            return out
        }
        guard across(true, []) == [11: "FINANZA/Banca X", 12: "0 INBOX"], across(false, []) == [11: "", 12: ""],
              across(false, [MailRule(mittente: "chi@boh.it", cartella: "7. PERSONALE")])[12] == "7. PERSONALE" else { fail("da una casella all'altra") }

        // Scambio con Claude.
        let inv = MailHandoff.inventory(list, account: a, tree: .numbered, existing: existing)
        guard (try? MailHandoff.write(inv, to: dir)) != nil, inv.mittenti.count == 3 else { fail("inventario") }
        let json = #"{"versione":1,"tipo":"posta","casella":"AAA","regole":[{"mittente":"Info@Enel.it","cartella":"Casa/Luce"},{"mittente":"x@y.it","cartella":"Cestino"},{"mittente":"amico@example.com","cartella":""}],"unisci":[{"da":"PERSONALE/Banca X","a":"FINANZA/Banca X"},{"da":"INBOX","a":"X"}]}"#
        guard let p = try? MailHandoff.read(Data(json.utf8), account: "AAA"), p.rules.count == 2, p.refused == 2, p.merges.count == 1, p.rules[0].mittente == "info@enel.it",
              (try? MailHandoff.read(Data(json.utf8), account: "BBB")) == nil else { fail("proposta di Claude") }

        // Annulla: ritrova la mail anche con un numero nuovo; due mail indistinguibili non si toccano.
        let s = msg(1)
        let mv = MailMove(id: UUID(), row: s.id, from: "INBOX", to: "Casa", address: s.address, subject: s.subject, key: s.key, state: .moved)
        let written = c.messages.filter { $0.account == "AAA" }
        guard MailSorter.writers(written) == ["me@icloud.com"] else { fail("indirizzi propri \(MailSorter.writers(written))") }
        guard MailSorter.unexpected(["4. FINANZA", "4. FINANZA/Banche", "7. PERSONALE"], existing: ["4  FINANZA/Rate", "7. PERSONALE/Viaggi"]) == ["4. FINANZA", "4. FINANZA/Banche"] else { fail("indice rimasto indietro") }
        // «Rate in corso»: niente entra, niente esce, e la posta nuova di quei mittenti resta in arrivo.
        func box(_ id: Int64, _ path: String) -> MailMsg {
            MailMsg(id: id, account: "AAA", box: path, kind: path == "INBOX" ? .inbox : .user, address: "rate@paypal.it", name: "PayPal", subject: "Rata \(id)", date: Date(timeIntervalSince1970: 1_700_000_000), size: 1, read: true, flagged: false, bulk: false, places: [])
        }
        let casa = "4. FINANZA E FISCO/Rate in corso/PRATICA 1"
        let pratiche = [box(1, "INBOX"), box(2, casa), box(3, casa), box(4, casa)]
        let out = [MailMerge(da: casa, a: "Altro")]
        let free = MailSorter.movable(pratiche, account: a, scope: .all, keepDays: 0, merges: out, now: now)
        func goes(_ r: [MailRule]) -> [String] {
            MailSorter.plan(free, rules: r, tree: .numbered, existing: [casa], habits: MailSorter.habits(pratiche), merges: out).map(\.folder)
        }
        guard free.map(\.id) == [1], goes([]) == [""], goes([MailRule(mittente: "@paypal.it", cartella: casa)]) == [""],
              goes([MailRule(mittente: "@paypal.it", cartella: "Acquisti")]) == ["Acquisti"], !MailSorter.isLocked("Rate in corso vecchie") else { fail("rate in corso \(free.map(\.id)) \(goes([])) \(goes([MailRule(mittente: "@paypal.it", cartella: casa)])) \(goes([MailRule(mittente: "@paypal.it", cartella: "Acquisti")]))") }
        // Le mail inviate seguono il destinatario, ma solo se la cartella è una e non riguarda le rate.
        guard msg(4).to == ["amico@example.com", "info@enel.it"], msg(1).to.isEmpty else { fail("destinatari \(msg(4).to)") }
        func inviata(_ id: Int64, _ to: [String], flagged: Bool = false) -> MailMsg {
            var m = at(id, "Sent Messages", "me@icloud.com", flagged: flagged); m.to = to; return m
        }
        let scritte = [inviata(1, ["amico@example.com"]), inviata(2, ["amico@example.com", "info@enel.it"]), inviata(3, ["amico@example.com", "boh@boh.it"]),
                       inviata(4, ["rate@paypal.it"]), inviata(5, ["boh@boh.it"]), inviata(6, ["amico@example.com", "rate@paypal.it"]),
                       inviata(7, ["amico@example.com"], flagged: true), inviata(8, ["me@icloud.com"]), inviata(9, ["x@no.it"]), at(10, "INBOX", "amico@example.com")]
        func seguono(_ days: Int) -> [Int64: String] {
            var out: [Int64: String] = [:]
            for g in MailSorter.sentPlan(scritte, account: a, rules: [MailRule(mittente: "@example.com", cartella: "3. BUSINESS/Amico"), MailRule(mittente: "@no.it", cartella: "")],
                                         habits: ["info@enel.it": "Casa", "rate@paypal.it": "", "x@no.it": "Casa"], existing: [], keepDays: days, now: now) {
                if !g.sent { fail("gruppo delle inviate") }
                for m in g.messages { out[m.id] = g.folder }
            }
            return out
        }
        guard seguono(0) == [1: "3. BUSINESS/Amico", 3: "3. BUSINESS/Amico"], seguono(60).isEmpty else { fail("mail inviate \(seguono(0))") }
        // I registri della 2.1.0 non hanno il nome del mittente: si devono leggere lo stesso.
        guard mv.outcome.contains("Casa"), let raw = try? JSONEncoder().encode(mv), !String(decoding: raw, as: UTF8.self).contains("\"name\""),
              (try? JSONDecoder().decode(MailMove.self, from: raw)) == mv else { fail("registro delle mail spostate") }
        var t = s; t = MailMsg(id: 99, account: t.account, box: "Casa", kind: .user, address: t.address, name: t.name, subject: t.subject, date: t.date,
                               size: t.size, read: t.read, flagged: t.flagged, bulk: t.bulk, places: ["Casa"])
        guard MailUndo.find([mv], in: [t], account: "AAA").found.first?.msg.id == 99, MailUndo.find([mv], in: [s], account: "AAA").missing.count == 1,
              MailUndo.find([mv], in: [t, t], account: "AAA").found.isEmpty else { fail("annulla") }
        // Mail doppie: se ne mette da parte una sola volta la copia, mai l'originale, mai nel dubbio e mai dalle «Rate in corso».
        func dup(_ id: Int64, _ path: String, code: Int64 = 7, size: Int64 = 10, subject: String = "Ricevuta", flagged: Bool = false, read: Bool = true, places: Set<String>? = nil) -> MailMsg {
            MailMsg(id: id, account: "AAA", box: path, kind: MailBoxKind.of(path: path), address: "info@negozio.it", name: "", subject: subject, date: now, size: size, read: read,
                    flagged: flagged, bulk: false, places: places ?? [path], sent: now, code: code)
        }
        func extra(_ l: [MailMsg]) -> [Int64] { MailSorter.copies(l, account: a).map(\.id) }
        guard extra([dup(1, "Casa"), dup(2, "Casa"), dup(3, "Casa")]) == [2, 3], extra([dup(1, "Casa", read: false), dup(2, "Casa")]) == [1],
              extra([dup(1, "Casa"), dup(2, "Casa", flagged: true)]) == [1], extra([dup(1, "Casa", flagged: true), dup(2, "Casa", flagged: true)]) == [],
              extra([dup(1, "Casa"), dup(2, "Altro")]) == [], extra([dup(1, "Casa"), dup(2, "Casa", code: 8)]) == [], extra([dup(1, "Casa"), dup(2, "Casa", subject: "Altra")]) == [],
              extra([dup(1, "Casa", code: 0), dup(2, "Casa", code: 0)]) == [2], extra([dup(1, "Casa", code: 0), dup(2, "Casa", code: 0, size: 11)]) == [],
              extra([dup(1, casa), dup(2, casa)]) == [], extra([dup(1, MailSorter.bin), dup(2, MailSorter.bin)]) == [], extra([dup(1, "Sent Messages"), dup(2, "Sent Messages")]) == [],
              extra([dup(1, "Casa", places: ["Casa", "Altro"]), dup(2, "Casa", places: ["Casa", "Altro"])]) == [] else { fail("mail doppie") }
        // Le copie messe da parte non si riprendono e non fanno da casa al mittente; se si annulla, ognuna si riporta una volta sola.
        let parte = [dup(1, "Casa"), dup(2, MailSorter.bin), dup(3, MailSorter.bin), dup(4, MailSorter.bin)]
        let via = [2, 3].map { MailMove(id: UUID(), row: Int64($0), from: "Casa", to: MailSorter.bin, address: "info@negozio.it", subject: "Ricevuta", key: parte[0].key, state: .moved) }
        guard MailSorter.habits(parte) == ["info@negozio.it": "Casa"], MailSorter.movable(parte, account: a, scope: .all, keepDays: 0, now: now).map(\.id) == [1],
              MailUndo.find(via, in: parte, account: "AAA", copies: true).found.map(\.msg.id) == [2, 3],
              MailUndo.find(via, in: Array(parte.prefix(2)), account: "AAA", copies: true).missing.count == 1 else { fail("copie da parte") }
        // Il nome di aziende e persone si ricava da solo.
        for (who, n, want) in [("no-reply@mail.negozio.co.uk", "", "Negozio"), ("hello@quadlockx.com", "Quad Lock® Europe", "Quad Lock"), ("info_at_bottega_com_ab12_cd34@icloud.com", "Bottega", "Bottega"),
                               ("giulia.r@gmail.com", "GIULIA ROSSI", "Giulia Rossi"), ("x77@libero.it", "", ""), ("offerte@gmail.com", "Super Offerte", ""), ("a@g.shopifyemail.com", "Bottega Blu tramite Shop", "Bottega Blu"),
                               ("info@enel.it", "Enel/../Energia: tua", "Enel"), ("avvisi@fisco.gov.it", "", "Fisco")] where MailSorter.senderName(address: who, name: n) != want {
            fail("nome di \(who): «\(MailSorter.senderName(address: who, name: n))»")
        }
        func da(_ id: Int64, _ who: String, _ n: String, _ path: String = "INBOX", bulk: Bool = false) -> MailMsg {
            MailMsg(id: id, account: "AAA", box: path, kind: MailBoxKind.of(path: path), address: who, name: n, subject: "x", date: now, size: 1, read: true, flagged: false, bulk: bulk, places: [path])
        }
        let varie = [da(1, "info@enel.it", "Enel"), da(2, "bolletta@casa.enel.it", "Enel Energia"), da(3, "giulia.r@gmail.com", "Giulia Rossi"), da(4, "giulia.r@gmail.com", "Giulia Rossi"),
                     da(5, "ciao@udemy.com", "Udemy"), da(6, "chi@boh.example", ""), da(7, "news@bottega.example", "Bottega", bulk: true), da(8, "news@bottega.example", "Bottega", bulk: true),
                     da(9, "ciao@zoom.us", "Zoom", "8. TECNOLOGIA"), da(10, "ciao@zoom.us", "Zoom", "8. TECNOLOGIA"), da(11, "mio@amici.example", "Mio", "Le mie cose"), da(12, "rate@paypal.it", "PayPal")]
        let solite = MailSorter.habits(varie).merging(["rate@paypal.it": ""]) { a, _ in a }
        let own1 = MailSorter.ownFolders(varie, habits: solite, existing: ["8. TECNOLOGIA", "Le mie cose"])
        var fine: [Int64: String] = [:]
        for g in MailSorter.plan(varie, rules: [], tree: .numbered, existing: ["8. TECNOLOGIA", "Le mie cose"], habits: solite, own: own1) { for m in g.messages { fine[m.id] = g.folder } }
        let attese: [Int64: String] = [1: "4. FINANZA E FISCO/Utenze/Enel", 2: "4. FINANZA E FISCO/Utenze/Enel", 3: "7. PERSONALE/Persone/Giulia Rossi", 4: "7. PERSONALE/Persone/Giulia Rossi", 5: "5. FORMAZIONE", 6: "",
                                      7: "9. NEWSLETTER/Bottega", 8: "9. NEWSLETTER/Bottega", 9: "8. TECNOLOGIA/Zoom", 10: "8. TECNOLOGIA/Zoom", 11: "", 12: ""]
        guard fine == attese else { fail("cartella per mittente \(fine)") }
        print("Posta ok: \(c.messages.count) mail finte, \(MailSorter.plan(list, rules: rules, tree: .numbered, existing: existing).count) gruppi")
    }
}
