import Foundation
import SwiftUI
import AppKit

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
    func reset() { lock.lock(); value = false; lock.unlock() }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var report: ScanReport?
    @Published var isScanning = false
    @Published var phase = ""
    @Published var detail = ""
    @Published var fullDiskAccess = Safety.hasFullDiskAccess()
    @Published var disk = DiskInfo.current()
    @Published var wasCancelled = false

    private let flag = CancelFlag()

    func startScan() {
        guard !isScanning else { return }
        isScanning = true
        wasCancelled = false
        phase = "Avvio…"
        detail = ""
        flag.reset()
        fullDiskAccess = Safety.hasFullDiskAccess()
        let flag = self.flag

        Task.detached(priority: .userInitiated) { [weak self] in
            let scanner = Scanner(isCancelled: { flag.isCancelled }, progress: { phase, detail in
                Task { @MainActor [weak self] in
                    self?.phase = phase
                    self?.detail = detail
                }
            })
            let result = scanner.run()
            let cancelled = flag.isCancelled
            await MainActor.run { [weak self] in
                guard let self else { return }
                if cancelled {
                    self.wasCancelled = true
                } else {
                    self.report = result
                }
                self.isScanning = false
                self.disk = DiskInfo.current()
            }
        }
    }

    func cancelScan() { flag.cancel() }

    func refreshPermissions() { fullDiskAccess = Safety.hasFullDiskAccess() }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
