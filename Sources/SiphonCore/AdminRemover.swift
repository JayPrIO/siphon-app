import Foundation

/// Handles items that need an administrator.
///
/// Siphon has no root helper. Finder moves the files, showing the standard
/// macOS password prompt, so they land in the Trash and can be put back. The
/// few commands that must run as root are Apple's own tools with arguments
/// limited to plain identifiers.
public struct AdminRemover: Sendable {
    typealias Runner = @Sendable (_ arguments: [String]) -> ProcessRunner.Output
    let policy: SafetyPolicy
    let run: Runner

    public init(layout: SystemLayout) {
        self.init(layout: layout) { ProcessRunner.run("/usr/bin/osascript", $0, timeout: 900) }
    }

    init(layout: SystemLayout, run: @escaping Runner) {
        policy = SafetyPolicy(layout: layout)
        self.run = run
    }

    static let finderScript = """
    on run argv
        set targets to {}
        repeat with itemPath in argv
            set end of targets to POSIX file (contents of itemPath)
        end repeat
        with timeout of 800 seconds
            tell application "Finder" to delete targets
        end timeout
    end run
    """

    /// Stops background jobs and clears installer records. Returns the shell
    /// command, or nil when there is nothing to do.
    static func rootCommand(jobLabels: [String], receipts: [String], links: [String]) -> String? {
        let commands = jobLabels.filter(isPlainIdentifier).map { "/bin/launchctl bootout system/\($0)" }
            + receipts.filter(isPlainIdentifier).map { "/usr/sbin/pkgutil --forget \($0)" }
            + links.filter { $0.parentPath == "/usr/local/bin" && isPlainIdentifier($0.lastComponent) }.map { "/bin/rm -f \($0)" }
        return commands.isEmpty ? nil : (commands + ["true"]).joined(separator: "; ")
    }

    static func isPlainIdentifier(_ text: String) -> Bool {
        text.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._+-]*\z"#, options: .regularExpression) != nil
    }

    /// Removes an app and leftovers that need an administrator.
    public func remove(app: AppBundle?, leftovers: [Leftover], receipts: [String] = []) -> RemovalReport {
        var report = RemovalReport()
        var paths: [String] = []
        var links: [String] = []

        if let app {
            do { try policy.validateApp(app.path) } catch {
                report.failures.append(.init(path: app.path, reason: Remover.explain(error)))
                return report
            }
            paths.append(app.path)
        }
        for item in leftovers {
            do {
                try policy.validateLeftover(item.path)
                guard FileIdentity(path: item.path) == item.identity else {
                    report.failures.append(.init(path: item.path, reason: "It changed since the scan, so it was left alone."))
                    continue
                }
                // Finder may follow a symlink, so links are never handed to it.
                if (try? FileManager.default.destinationOfSymbolicLink(atPath: item.path)) != nil { links.append(item.path) }
                else { paths.append(item.path) }
            } catch SafetyPolicy.Violation.missing {
                continue
            } catch {
                report.failures.append(.init(path: item.path, reason: Remover.explain(error)))
            }
        }

        let daemons = policy.layout.system("/Library/LaunchDaemons")
        let labels = paths.filter { $0.isInside(daemons) }.compactMap { LaunchJob(path: $0, isSystemWide: true)?.label }
        // Never forget a receipt that belongs to macOS.
        let receipts = receipts.filter { !$0.lowercased().hasPrefix("com.apple.") }

        if !paths.isEmpty {
            let output = run(["-e", Self.finderScript, "--"] + paths)
            let left = paths.filter { FileIdentity(path: $0) != nil }
            report.removed += paths.filter { !left.contains($0) }
            report.failures += left.map { .init(path: $0, reason: Self.explain(output)) }
            if let app, left.contains(app.path) { return report } // cancelled: change nothing else
        }
        if let command = Self.rootCommand(jobLabels: labels, receipts: receipts, links: links) {
            // The command holds only plain identifiers, so it needs no escaping.
            let output = run(["-e", "do shell script \"\(command)\" with administrator privileges"])
            for link in links {
                if FileIdentity(path: link) == nil { report.removed.append(link) }
                else { report.failures.append(.init(path: link, reason: Self.explain(output))) }
            }
            if !output.succeeded, !labels.isEmpty {
                report.failures.append(.init(path: daemons, reason: "Its background service keeps running until you restart the Mac."))
            }
        }
        return report
    }

    static func explain(_ output: ProcessRunner.Output) -> String {
        if output.stderr.contains("-128") { return "The password request was cancelled." }
        if output.stderr.contains("-1743") { return "Allow Siphon to control Finder in System Settings > Privacy & Security > Automation." }
        return "Finder could not move it to the Trash."
    }
}

/// Small clean-up steps that only affect the current user.
public enum UserSession {
    /// Stops a per-user background job before its file is removed.
    public static func stopJob(at path: String) {
        guard let job = LaunchJob(path: path, isSystemWide: false), AdminRemover.isPlainIdentifier(job.label) else { return }
        _ = ProcessRunner.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(job.label)"], timeout: 15)
    }

    /// Clears the app's camera, microphone and other privacy permissions. macOS
    /// only accepts this while the app is still installed.
    public static func resetPermissions(of bundleID: String) {
        guard AdminRemover.isPlainIdentifier(bundleID), !bundleID.lowercased().hasPrefix("com.apple.") else { return }
        _ = ProcessRunner.run("/usr/bin/tccutil", ["reset", "All", bundleID], timeout: 15)
    }
}
