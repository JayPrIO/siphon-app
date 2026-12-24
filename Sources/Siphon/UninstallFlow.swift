import AppKit
import Observation
import SiphonCore

/// One uninstall, from scan to result.
@MainActor @Observable
final class UninstallFlow {
    enum Stage: Equatable { case scanning, review, working(String), finished }

    let app: AppBundle
    let cask: Cask?
    private unowned let model: AppModel
    private(set) var fingerprint: Fingerprint?

    var stage: Stage = .scanning
    var leftovers: [Leftover] = []
    var unreadable: [String] = []
    var sizes: [String: Int64] = [:]
    var selected: Set<String> = []
    var resetsPermissions = true
    var isAppInstalled = true
    var report: RemovalReport?
    var problem: String?

    // Homebrew step
    var showsBrew = false
    var isBrewRunning = false
    var isWaitingForTerminal = false
    var brewProblem: String?

    // Quit prompt
    var showsQuit = false
    private var afterQuit: (() -> Void)?

    init(app: AppBundle, cask: Cask?, model: AppModel) {
        self.app = app
        self.cask = cask
        self.model = model
    }

    /// Picks up the leftovers of an app that is already gone.
    convenience init(resuming fingerprint: Fingerprint, model: AppModel) {
        self.init(app: fingerprint.app, cask: fingerprint.cask, model: model)
        self.fingerprint = fingerprint
        isAppInstalled = false
    }

    var isBusy: Bool {
        if case .working = stage { return true }
        return isBrewRunning || isWaitingForTerminal
    }
    /// Homebrew has to go first, or its records would be left behind.
    var needsBrew: Bool { cask != nil && isAppInstalled }
    /// Other apps the same cask installed. Homebrew removes them together.
    var brewAlsoRemoves: [String] {
        guard let cask else { return [] }
        return model.inventory.apps.filter { $0.path != app.path && model.homebrew.cask(for: $0) == cask }.map(\.name)
    }
    var brewNeedsTerminal: Bool { cask?.needsAdmin == true || FileAccess.needsAdmin(app.path) }
    var selectedItems: [Leftover] { leftovers.filter { selected.contains($0.path) } }
    var selectedSize: Int64 {
        selectedItems.reduce(isAppInstalled ? model.sizes[app.path] ?? 0 : 0) { $0 + (sizes[$1.path] ?? 0) }
    }

    func scan() async {
        let app = app, homebrew = model.homebrew, layout = model.layout
        let snapshot: Fingerprint
        if let fingerprint { snapshot = fingerprint } else {
            snapshot = await Task.detached { Fingerprint.capture(app, homebrew: homebrew) }.value
            fingerprint = snapshot
        }
        let result = await Task.detached {
            // Other apps may have come or gone, so list them again.
            LeftoverScanner(layout: layout).scan(snapshot, installed: .scan(layout))
        }.value
        let known = Set(leftovers.map(\.path))
        leftovers = result.leftovers
        unreadable = result.unreadable
        // Keep the user's own choices when scanning a second time.
        selected = Set(result.leftovers.filter { known.contains($0.path) ? selected.contains($0.path) : $0.isPreselected }.map(\.path))
        isAppInstalled = FileIdentity(path: app.path) != nil
        if stage == .scanning { stage = .review }
        let paths = leftovers.map(\.path)
        sizes = await Task.detached { Dictionary(uniqueKeysWithValues: paths.map { ($0, FileAccess.size(of: $0)) }) }.value
    }

    // MARK: Quitting

    private var runningCopies: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            guard let path = $0.bundleURL?.path else { return false }
            return path == app.path || path.hasPrefix(app.path + "/")
        }
    }

    private func whenQuit(_ action: @escaping () -> Void) {
        if runningCopies.isEmpty { action() } else {
            afterQuit = action
            showsQuit = true
        }
    }

    func quitAndContinue() {
        Task {
            runningCopies.forEach { $0.terminate() }
            for _ in 0..<40 where !runningCopies.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            if runningCopies.isEmpty { afterQuit?() } else {
                problem = "\(app.name) is still open. Save your work and quit it, then try again."
            }
            afterQuit = nil
        }
    }

    // MARK: Homebrew

    func startBrew() {
        whenQuit { [self] in
            brewProblem = nil
            showsBrew = true
        }
    }

    func runBrew() {
        guard let cask, let fingerprint else { return }
        brewProblem = nil
        // Saved first, so the leftovers can be found even if Siphon is closed.
        model.rememberUnfinished(fingerprint)
        let permissions = resetsPermissions ? app.bundleID : nil
        if brewNeedsTerminal {
            do {
                let script = try HomebrewUninstaller().terminalScript(for: cask)
                guard NSWorkspace.shared.open(script) else { throw CocoaError(.fileReadUnknown) }
                isWaitingForTerminal = true
                Task {
                    if let permissions { await Task.detached { UserSession.resetPermissions(of: permissions) }.value }
                    while isWaitingForTerminal, Homebrew.isInstalled(cask) { try? await Task.sleep(for: .seconds(1)) }
                    if isWaitingForTerminal { await finishBrew() }
                }
            } catch { brewProblem = "Terminal could not be opened. Run “\(cask.uninstallCommand)” yourself, then continue." }
        } else {
            isBrewRunning = true
            Task {
                brewProblem = await Task.detached {
                    if let permissions { UserSession.resetPermissions(of: permissions) }
                    return HomebrewUninstaller().run(cask)
                }.value
                isBrewRunning = false
                if brewProblem == nil { await finishBrew() }
            }
        }
    }

    /// Moves on once brew is done. The user's word is checked against the disk.
    func finishBrew() async {
        guard let cask else { return }
        guard !Homebrew.isInstalled(cask) else {
            brewProblem = "Homebrew still lists \(cask.token) as installed."
            return
        }
        isWaitingForTerminal = false
        showsBrew = false
        stage = .scanning
        await model.refresh()
        await scan()
        if leftovers.isEmpty { model.forgetUnfinished(app) }
    }

    /// The user wants to leave these files where they are.
    func keepLeftovers() {
        model.forgetUnfinished(app)
        model.select(nil)
    }

    func cancelBrew() {
        isWaitingForTerminal = false
        showsBrew = false
    }

    // MARK: Removing

    func startRemoval() {
        whenQuit { [self] in Task { await remove() } }
    }

    private func remove() async {
        guard let fingerprint else { return }
        stage = .working("Moving to the Trash")
        let layout = model.layout, items = selectedItems, resets = resetsPermissions
        report = await Task.detached {
            Uninstaller(layout: layout).run(fingerprint, leftovers: items, resettingPermissions: resets) { [weak self] step in
                Task { @MainActor in
                    if case .working = self?.stage { self?.stage = .working(step.hasPrefix("/") ? "Moving \((step as NSString).lastPathComponent)" : step) }
                }
            }
        }.value
        let isGone = FileIdentity(path: app.path) == nil
        if isGone, report?.failures.isEmpty == false { model.rememberUnfinished(fingerprint) }
        else { model.forgetUnfinished(app) }
        await model.refresh()
        await scan()
        stage = .finished
    }
}
