import AppKit
import Observation
import SiphonCore

enum Page: String, CaseIterable, Identifiable {
    case uninstall = "Uninstall", cleanup = "Clean Up", history = "History"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .uninstall: "app.dashed"
        case .cleanup: "bubbles.and.sparkles"
        case .history: "clock.arrow.circlepath"
        }
    }
}

@MainActor @Observable
final class AppModel {
    let layout: SystemLayout
    var page: Page = .uninstall
    var inventory = AppInventory(apps: [])
    var homebrew = Homebrew(casks: [])
    var sizes: [String: Int64] = [:]
    var isLoading = true
    var hasFullDiskAccess = true
    var flow: UninstallFlow?
    /// Apps that are gone but still have leftovers to review.
    var unfinished: [Fingerprint] = []
    let unfinishedStore: UnfinishedStore
    let cleanup: CleanupModel
    private var sizing: Task<Void, Never>?

    init(layout: SystemLayout = .current) {
        self.layout = layout
        cleanup = CleanupModel(layout: layout)
        unfinishedStore = UnfinishedStore(layout: layout)
        checkAccess()
    }

    func checkAccess() {
        // Only readable with Full Disk Access. Trying also makes macOS list
        // Siphon in the Full Disk Access settings.
        let probe = open(layout.library("Application Support/com.apple.TCC/TCC.db"), O_RDONLY)
        hasFullDiskAccess = probe >= 0
        if probe >= 0 { close(probe) }
    }

    func refresh() async {
        let layout = layout
        (inventory, homebrew) = await Task.detached { (AppInventory.scan(layout), Homebrew.scan(layout)) }.value
        unfinished = unfinishedStore.all()
        isLoading = false
        checkAccess()
        measure()
    }

    /// Works out app sizes one at a time, so the disk stays free for real work.
    private func measure() {
        sizing?.cancel()
        let paths = inventory.apps.map(\.path).filter { sizes[$0] == nil }
        sizing = Task {
            for path in paths {
                let size = await Task.detached(priority: .utility) { FileAccess.size(of: path) }.value
                if Task.isCancelled { return }
                sizes[path] = size
            }
        }
    }

    func select(_ path: String?) {
        guard flow?.isBusy != true, flow?.app.path != path else { return }
        let flow: UninstallFlow
        if let app = inventory.apps.first(where: { $0.path == path }) {
            flow = UninstallFlow(app: app, cask: homebrew.cask(for: app), model: self)
        } else if let entry = unfinished.first(where: { $0.app.path == path }) {
            flow = UninstallFlow(resuming: entry, model: self)
        } else {
            self.flow = nil
            return
        }
        self.flow = flow
        Task { await flow.scan() }
    }

    /// Stops tracking an app's leftovers, because they were handled or are to be kept.
    func forgetUnfinished(_ app: AppBundle) {
        unfinishedStore.remove(app)
        unfinished = unfinishedStore.all()
    }

    func rememberUnfinished(_ fingerprint: Fingerprint) {
        unfinishedStore.save(fingerprint)
        unfinished = unfinishedStore.all()
    }

    /// Accepts an app dropped on the window.
    func drop(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { $0.pathExtension == "app" }) else { return false }
        let path = SystemLayout.canonical(url.path)
        guard inventory.apps.contains(where: { $0.path == path }) else { return false }
        page = .uninstall
        select(path)
        return true
    }

    /// A path as people read it, with "~" for the home folder.
    func display(_ path: String) -> String {
        if path == layout.home || path.hasPrefix(layout.home + "/") { return "~" + path.dropFirst(layout.home.count) }
        return path.hasPrefix(layout.root + "/") ? String(path.dropFirst(layout.root.count)) : path
    }

    /// Cache folders are named by ID. Show the app's name when it is installed.
    func appName(for folder: String) -> String {
        inventory.apps.first { $0.bundleID?.lowercased() == folder.lowercased() }?.name ?? folder
    }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    static func runningApps() -> RunningApps {
        let apps = NSWorkspace.shared.runningApplications
        return RunningApps(ids: apps.compactMap(\.bundleIdentifier),
                           names: apps.flatMap { [$0.localizedName, $0.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 } })
    }
}
