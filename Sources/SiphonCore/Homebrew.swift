import Foundation

/// A cask installed by Homebrew, read from the record brew keeps on disk.
public struct Cask: Sendable, Hashable, Codable {
    public let token: String
    public let prefix: String
    public var appNames: [String] = []
    public var relatedIDs: [String] = []
    public var launchLabels: [String] = []
    /// Paths and globs from the cask's uninstall and zap lists.
    public var paths: [String] = []
    /// True when brew will need an administrator password.
    public var needsAdmin = false

    public var uninstallCommand: String { "\(prefix)/bin/brew uninstall --cask \(token)" }
}

public struct Homebrew: Sendable {
    public let casks: [Cask]

    public init(casks: [Cask]) { self.casks = casks }

    public static func scan(_ layout: SystemLayout) -> Homebrew {
        let casks = [layout.system("/opt/homebrew"), layout.system("/usr/local")].flatMap { prefix -> [Cask] in
            let tokens = (try? FileManager.default.contentsOfDirectory(atPath: prefix + "/Caskroom")) ?? []
            return tokens.sorted().compactMap { read(token: $0, prefix: prefix) }
        }
        return Homebrew(casks: casks)
    }

    /// Tokens end up in a command, so only brew's own character set is accepted.
    static func isValid(token: String) -> Bool {
        token.range(of: #"\A[a-z0-9][a-z0-9@+._-]*\z"#, options: .regularExpression) != nil
    }

    static func read(token: String, prefix: String) -> Cask? {
        guard isValid(token: token) else { return nil }
        var cask = Cask(token: token, prefix: prefix)
        let folder = "\(prefix)/Caskroom/\(token)/.metadata"
        guard FileManager.default.fileExists(atPath: folder) else { return nil }
        guard let data = FileManager.default.contents(atPath: folder + "/INSTALL_RECEIPT.json"),
              let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let artifacts = receipt["uninstall_artifacts"] as? [[String: Any]]
        else { return cask } // Still a cask: brew knows how to uninstall it.

        for artifact in artifacts {
            if let app = artifact["app"] as? [Any] {
                let target = app.compactMap { ($0 as? [String: Any])?["target"] as? String }.first
                if let name = target ?? app.first as? String { cask.appNames.append(name.lastComponent) }
            }
            for stanza in ["uninstall", "zap"] {
                for step in artifact[stanza] as? [[String: Any]] ?? [] {
                    cask.relatedIDs += strings(step["quit"]) + strings(step["pkgutil"])
                    cask.launchLabels += strings(step["launchctl"])
                    cask.paths += strings(step["delete"]) + strings(step["trash"])
                    if stanza == "uninstall",
                       ["pkgutil", "launchctl", "delete", "kext", "script", "early_script"].contains(where: { step[$0] != nil }) {
                        cask.needsAdmin = true
                    }
                }
            }
        }
        return cask
    }

    private static func strings(_ value: Any?) -> [String] {
        if let text = value as? String { return [text] }
        return (value as? [Any])?.flatMap(strings) ?? []
    }

    /// Finds the cask that installed an app.
    public func cask(for app: AppBundle) -> Cask? {
        let file = app.path.lastComponent
        return casks.first { $0.appNames.contains(file) }
            ?? casks.first { $0.appNames.isEmpty && $0.paths.contains(app.path) }
            ?? app.bundleID.flatMap { id in casks.first { $0.appNames.isEmpty && $0.relatedIDs.contains(id) } }
    }

    public static func isInstalled(_ cask: Cask) -> Bool {
        FileManager.default.fileExists(atPath: "\(cask.prefix)/Caskroom/\(cask.token)")
    }
}
