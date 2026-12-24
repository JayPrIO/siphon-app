import Foundation

/// Runs a full removal in the only safe order: background jobs stop first, the
/// app goes next, and its data is touched only once the app is really gone.
public struct Uninstaller: Sendable {
    let remover: Remover
    let admin: AdminRemover
    let stopJob: @Sendable (String) -> Void
    let resetPermissions: @Sendable (String) -> Void

    public init(layout: SystemLayout) {
        self.init(remover: Remover(layout: layout), admin: AdminRemover(layout: layout),
                  stopJob: UserSession.stopJob(at:), resetPermissions: UserSession.resetPermissions(of:))
    }

    init(remover: Remover, admin: AdminRemover, stopJob: @escaping @Sendable (String) -> Void,
         resetPermissions: @escaping @Sendable (String) -> Void) {
        self.remover = remover
        self.admin = admin
        self.stopJob = stopJob
        self.resetPermissions = resetPermissions
    }

    public func run(_ fingerprint: Fingerprint, leftovers: [Leftover], resettingPermissions: Bool,
                    progress: @Sendable (String) -> Void = { _ in }) -> RemovalReport {
        let app = FileIdentity(path: fingerprint.app.path) == nil ? nil : fingerprint.app
        if app != nil, resettingPermissions, let id = fingerprint.app.bundleID { resetPermissions(id) }

        let adminItems = leftovers.filter { FileAccess.needsAdmin($0.path) }
        let userItems = leftovers.filter { !FileAccess.needsAdmin($0.path) }
        let adminApp = app.flatMap { FileAccess.needsAdmin($0.path) ? $0 : nil }

        var report = RemovalReport()
        if adminApp == nil, let app {
            // Prove the app itself can go before asking for a password.
            report = remover.remove(app: app, leftovers: [], name: app.name)
            guard FileIdentity(path: app.path) == nil else { return report }
        }

        // Labels are read from the job files, so stop the jobs while those exist.
        if adminApp == nil { stopJobs(leftovers) }

        var viaFinder: [String] = []
        if adminApp != nil || !adminItems.isEmpty {
            progress("Waiting for Finder and your password")
            // A receipt is only stale once the app it describes is removed.
            let receipts = fingerprint.cask == nil ? fingerprint.receipts.map(\.id) : []
            let result = admin.remove(app: adminApp, leftovers: adminItems, receipts: receipts)
            viaFinder = result.removed
            report.removed += result.removed
            report.failures += result.failures
            if let adminApp {
                guard FileIdentity(path: adminApp.path) == nil else { return report }
                stopJobs(userItems)
            }
        }

        let rest = remover.remove(app: nil, leftovers: userItems, name: fingerprint.app.name, progress: progress)
        report.removed += rest.removed
        report.failures += rest.failures
        report.needsAdmin += rest.needsAdmin
        report.recordID = remover.history.combine([report.recordID, rest.recordID].compactMap { $0 },
                                                  name: fingerprint.app.name, viaFinder: viaFinder)
        return report
    }

    private func stopJobs(_ items: [Leftover]) {
        for item in items where item.path.parentPath.lastComponent == "LaunchAgents" { stopJob(item.path) }
    }
}

extension RemovalHistory {
    /// Joins the records of one uninstall, so it can be undone in one step.
    func combine(_ ids: [UUID], name: String, viaFinder: [String]) -> UUID? {
        let parts = all().filter { ids.contains($0.id) }
        guard !parts.isEmpty || !viaFinder.isEmpty else { return nil }
        let joined = RemovalRecord(name: name, items: parts.flatMap(\.items), viaFinder: viaFinder.isEmpty ? nil : viaFinder)
        // Keep the originals unless the joined record is safely on disk.
        guard (try? save(joined)) != nil else { return ids.first }
        parts.forEach(forget)
        return joined.id
    }
}
