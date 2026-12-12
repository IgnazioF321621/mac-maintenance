import SwiftUI

@main
struct PuliziaMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Pulizia Mac") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowToolbarStyle(.unified)
    }
}
