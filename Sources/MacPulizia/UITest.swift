import SwiftUI
import AppKit

/// Prova automatica dell'interfaccia (usata da GitHub Actions): mostra le
/// schermate con tantissimi doppioni finti e le fa ridisegnare più volte.
@MainActor
enum UITest {
    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let model = AppModel()
        var report = ScanReport()
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("finto")
        var groups: [DuplicateGroup] = []
        for g in 0..<300 {
            let files = (0..<(g == 0 ? 400 : 6)).map { i in
                FileEntry(url: base.appendingPathComponent("backup\(i)/gruppo\(g)/workout_sets.json"),
                          size: 600_000, modified: Date().addingTimeInterval(Double(-i) * 3600))
            }
            groups.append(DuplicateGroup(size: 600_000, files: files))
        }
        report.duplicates = groups
        report.largeFiles = (0..<500).map { FileEntry(url: base.appendingPathComponent("grande\($0).mov"), size: 200_000_000, modified: nil) }
        model.report = report

        let views: [(String, AnyView)] = [
            ("Doppioni", AnyView(DuplicatesView())),
            ("File grandi", AnyView(LargeFilesView())),
            ("Panoramica", AnyView(OverviewView())),
            ("Finestra principale", AnyView(ContentView())),
        ]
        for (name, view) in views {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: view.environmentObject(model))
            window.orderFront(nil)
            for step in 0..<6 {
                switch step {
                case 1: model.selectAllCopies()
                case 2: model.selected.removeAll()
                case 3: model.selectAllCopies()
                case 4: window.setContentSize(NSSize(width: 800, height: 600))
                case 5: model.selected.removeAll()
                default: break
                }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            print("UI ok: \(name)")
            window.orderOut(nil)
        }

        // Finestra di revisione con tutte le copie selezionate.
        model.selectAllCopies()
        let sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        sheetWindow.contentView = NSHostingView(rootView: ReviewSheet().environmentObject(model))
        sheetWindow.orderFront(nil)
        for _ in 0..<4 {
            sheetWindow.contentView?.layoutSubtreeIfNeeded()
            sheetWindow.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        print("UI ok: Revisione (\(model.selected.count) elementi)")
        print("UI OK")
    }
}
