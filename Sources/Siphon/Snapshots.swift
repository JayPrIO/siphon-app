#if DEBUG
import AppKit
import SiphonCore
import SwiftUI

/// Draws the real screens off screen, against a made-up file tree, so the
/// interface can be checked without touching or showing anyone's real files.
@MainActor enum Snapshots {
    static func render(into folder: String) {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        application.appearance = NSAppearance(named: .aqua) // the off-screen renderer draws dark mode poorly
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["SIPHON_FAKE_ROOT"] else { return }
        let model = AppModel(layout: SystemLayout(home: root + "/Users/me", root: root))
        Task {
            await model.refresh()
            try? await Task.sleep(for: .milliseconds(300))
            save(RootView().environment(model), folder + "/1-start.png")
            for (index, name) in ["Notely", "Brewed"].enumerated() {
                model.select(model.inventory.apps.first { $0.name == name }?.path)
                while model.flow?.stage == .scanning { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .milliseconds(300))
                save(RootView().environment(model), folder + "/\(index + 2)-\(name).png")
                if name == "Brewed", let flow = model.flow { save(BrewSheet(flow: flow), folder + "/4-brew-sheet.png", size: nil) }
            }
            if let flow = model.flow {
                var report = RemovalReport()
                report.removed = ["/a", "/b", "/c"]
                report.failures = [.init(path: "/Library/LaunchDaemons/com.acme.brewed.plist", reason: "The password request was cancelled.")]
                flow.report = report
                flow.isAppInstalled = false
                flow.stage = .finished
                save(RootView().environment(model), folder + "/5-finished.png")
            }
            model.page = .cleanup
            await model.cleanup.scan()
            save(RootView().environment(model), folder + "/6-cleanup.png")
            model.page = .history
            save(RootView().environment(model), folder + "/7-history.png")
            save(AccessHelp(), folder + "/8-access.png", size: nil)
            exit(0)
        }
        application.run()
    }

    private static func save(_ view: some View, _ path: String, size: NSSize? = NSSize(width: 1000, height: 660)) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        RunLoop.main.run(until: .now + 0.5)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        window.close()
    }
}
#endif
