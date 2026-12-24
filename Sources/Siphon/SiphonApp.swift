import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["SIPHON_SNAPSHOTS"] {
            Snapshots.render(into: folder)
            return
        }
        #endif
        SiphonApp.main()
    }
}

struct SiphonApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Siphon", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 560)
                .task { await model.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.checkAccess()
                }
        }
        .defaultSize(width: 1000, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Refresh Apps") { Task { await model.refresh() } }.keyboardShortcut("r")
            }
        }
    }
}
