import Foundation
import AppKit

/// L'unico punto dell'app che parla con Mail (2.1). Sa fare solo tre cose: elencare le caselle, creare cartelle
/// e spostare una mail alla volta. Non elimina, non invia e non scrive nei file di Mail:
/// scripts/make-app.sh ferma la compilazione se qui compare altro.
enum MailMover {
    struct Failure: Error { let text: String; let denied: Bool }

    /// Cerca una casella dal percorso: prima intero («A/B»), poi un livello alla volta.
    private static let finder = """
    on trovaCasella(idAccount, percorso)
        tell application "Mail"
            set conto to first account whose id is idAccount
            try
                set c to mailbox percorso of conto
                get name of c
                return c
            end try
            set vecchi to AppleScript's text item delimiters
            set AppleScript's text item delimiters to "/"
            set parti to text items of percorso
            set AppleScript's text item delimiters to vecchi
            set c to conto
            repeat with p in parti
                set c to mailbox (p as text) of c
                get name of c
            end repeat
            return c
        end tell
    end trovaCasella

    """

    private static let accountsScript = """
    on run
        set righe to ""
        tell application "Mail"
            with timeout of 60 seconds
                repeat with a in accounts
                    set indirizzi to ""
                    try
                        repeat with e in (email addresses of a)
                            set indirizzi to indirizzi & (e as text) & ","
                        end repeat
                    end try
                    set righe to righe & (id of a) & tab & (name of a) & tab & indirizzi & linefeed
                end repeat
            end timeout
        end tell
        return righe
    end run
    """

    /// Argomenti: account, cartelle. Dice quali Mail conosce già, senza creare nulla.
    private static let presentScript = finder + """
    on run argv
        set righe to ""
        repeat with i from 2 to count of argv
            set esito to "no"
            try
                my trovaCasella(item 1 of argv, item i of argv)
                set esito to "si"
            end try
            set righe to righe & esito & linefeed
        end repeat
        return righe
    end run
    """

    /// Argomenti: account, cartelle (prima quelle che contengono le altre). Crea solo quelle che mancano.
    private static let foldersScript = finder + """
    on run argv
        set idAccount to item 1 of argv
        set righe to ""
        repeat with i from 2 to count of argv
            set percorso to item i of argv
            set esito to "manca"
            try
                my trovaCasella(idAccount, percorso)
                set esito to "ok"
            on error
                try
                    tell application "Mail"
                        with timeout of 60 seconds
                            set conto to first account whose id is idAccount
                            tell conto to make new mailbox with properties {name:percorso}
                        end timeout
                    end tell
                end try
                repeat 10 times
                    try
                        my trovaCasella(idAccount, percorso)
                        set esito to "ok"
                        exit repeat
                    on error
                        delay 1
                    end try
                end repeat
            end try
            set righe to righe & esito & linefeed
        end repeat
        return righe
    end run
    """

    /// Argomenti: account di partenza, account di arrivo, da, a, poi coppie numero della mail + indirizzo del mittente atteso.
    /// Ogni mail si cerca per numero e si sposta da sola: spostandole a gruppi, Mail può prenderne una sbagliata.
    private static let moveScript = finder + """
    on run argv
        set idAccount to item 1 of argv
        set origine to my trovaCasella(idAccount, item 3 of argv)
        set destinazione to my trovaCasella(item 2 of argv, item 4 of argv)
        set righe to ""
        repeat with i from 5 to (count of argv) by 2
            set numero to (item i of argv) as integer
            set atteso to item (i + 1) of argv
            set esito to "errore"
            try
                tell application "Mail"
                    with timeout of 60 seconds
                        set trovate to (messages of origine whose id is numero)
                        if (count of trovate) is not 1 then
                            set esito to "manca"
                        else
                            set m to item 1 of trovate
                            if (sender of m) contains atteso then
                                set esito to "incerta"
                                move m to destinazione
                                set esito to "ok"
                            else
                                set esito to "diversa"
                            end if
                        end if
                    end timeout
                end tell
            end try
            set righe to righe & esito & linefeed
        end repeat
        return righe
    end run
    """

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    private static func run(_ script: String, _ args: [String], limit: TimeInterval) throws -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"] + args
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        do { try p.run() } catch { throw Failure(text: "Non riesco a parlare con Mail: \(error.localizedDescription)", denied: false) }
        let out = Box(), err = Box(), group = DispatchGroup()
        for (pipe, box) in [(output, out), (errors, err)] {
            DispatchQueue.global().async(group: group) { box.set(pipe.fileHandleForReading.readDataToEndOfFile()) }
        }
        input.fileHandleForWriting.write(Data(script.utf8))
        try? input.fileHandleForWriting.close()
        let expired = CancelFlag()
        let killer = DispatchWorkItem { if p.isRunning { expired.cancel(); p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
        p.waitUntilExit()
        killer.cancel()
        _ = group.wait(timeout: .now() + 5)
        let message = String(decoding: err.value, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            if message.contains("-1743") {
                throw Failure(text: "macOS non permette a Neatnik di usare Mail. Apri Impostazioni di Sistema > Privacy e sicurezza > Automazione e attiva «Mail» sotto Neatnik.", denied: true)
            }
            if expired.isCancelled { throw Failure(text: "Mail non ha risposto in tempo.", denied: false) }
            throw Failure(text: "Mail ha risposto con un errore: \(message.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))", denied: false)
        }
        return String(decoding: out.value, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Le caselle di posta con i loro indirizzi. Apre Mail, se è chiusa.
    static func accounts() throws -> [MailAccount] {
        try run(accountsScript, [], limit: 90).compactMap { line in
            let f = line.components(separatedBy: "\t")
            guard f.count >= 3, !f[0].isEmpty else { return nil }
            return MailAccount(id: f[0], name: f[1], addresses: Set(f[2].lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }))
        }
    }

    /// Quali di queste cartelle Mail conosce già.
    static func present(_ paths: [String], account: String) throws -> [String] {
        guard !paths.isEmpty else { return [] }
        let res = try run(presentScript, [account] + paths, limit: 60)
        return paths.enumerated().filter { res.indices.contains($0.offset) && res[$0.offset] == "si" }.map(\.element)
    }

    /// Crea le cartelle e restituisce quelle che Mail non ha creato.
    static func createFolders(_ paths: [String], account: String) throws -> [String] {
        guard !paths.isEmpty else { return [] }
        let res = try run(foldersScript, [account] + paths, limit: 60 + Double(paths.count) * 75)
        return paths.enumerated().filter { !res.indices.contains($0.offset) || res[$0.offset] != "ok" }.map(\.element)
    }

    static func isMailOpen() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty }

    enum Outcome: String { case ok, manca, diversa, errore, incerta }

    static func move(_ mails: [(row: Int64, address: String)], account: String, into: String, from: String, to: String) throws -> [Outcome] {
        let res = try run(moveScript, [account, into, from, to] + mails.flatMap { ["\($0.row)", $0.address] }, limit: 60 + Double(mails.count) * 65)
        return mails.indices.map { res.indices.contains($0) ? (Outcome(rawValue: res[$0]) ?? .incerta) : .incerta }
    }
}
