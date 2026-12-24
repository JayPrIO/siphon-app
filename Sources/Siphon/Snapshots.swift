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
        let scenarioApp = environment["SIPHON_SCENARIO"]
        let layout: SystemLayout
        if let root = environment["SIPHON_FAKE_ROOT"] { layout = SystemLayout(home: root + "/Users/me", root: root) }
        // The real Mac is only ever used with an app planted for testing.
        else if scenarioApp?.hasPrefix("Throwaway ") == true { layout = .current } else { return }
        let model = AppModel(layout: layout)
        if let scenarioApp {
            application.setActivationPolicy(.accessory)
            Task { await brewScenario(model, name: scenarioApp) }
            application.run()
            return
        }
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
                if let paperboy = model.inventory.apps.first(where: { $0.name == "Paperboy" }) {
                    model.unfinished = [Fingerprint(app: paperboy)]
                    flow.isAppInstalled = false
                    save(RootView().environment(model), folder + "/9-unfinished.png")
                }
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

    /// Runs the whole Homebrew flow in a live window and reports what is left
    /// on screen. The fake tree supplies a stand-in for brew.
    private static func brewScenario(_ model: AppModel, name: String) async {
        let host = NSHostingView(rootView: RootView().environment(model))
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 1000, height: 660), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func report(_ step: String, _ other: AppModel? = nil) {
            let model = other ?? model
            print(step, "app:", model.flow?.app.name ?? "NONE", "stage:", model.flow.map { "\($0.stage)" } ?? "-",
                  "leftovers:", model.flow?.leftovers.count ?? 0, "unfinished:", model.unfinished.map(\.app.name))
        }
        await model.refresh()
        await pause(500)
        model.select(model.inventory.apps.first { $0.name == name }?.path)
        await pause(1000)
        report("before brew  ")
        model.flow?.startBrew()
        await pause(800)
        model.flow?.runBrew()
        for _ in 0..<120 where model.flow?.isAppInstalled == true { await pause(250) }
        await pause(500)
        report("after brew   ")
        // Wander off to another app, as people do, then restart Siphon.
        model.select(model.inventory.apps.first { $0.name != name }?.path)
        await pause(1000)
        report("other app    ")
        let restarted = AppModel(layout: model.layout)
        host.rootView = RootView().environment(restarted)
        await restarted.refresh()
        await pause(500)
        restarted.select(restarted.unfinished.first { $0.app.name == name }?.app.path)
        await pause(1000)
        report("resumed      ", restarted)
        let paths = restarted.flow?.leftovers.map(\.path) ?? []
        paths.forEach { print("   ", $0) }
        restarted.flow?.startRemoval()
        for _ in 0..<40 where restarted.flow?.stage != .finished { await pause(250) }
        report("removed      ", restarted)
        print("still on disk:", paths.filter { FileIdentity(path: $0) != nil }, "failures:", restarted.flow?.report?.failures.map(\.reason) ?? [])
        exit(0)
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
