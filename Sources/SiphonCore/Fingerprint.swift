import Foundation

/// Everything that identifies an app's files, collected while the app still
/// exists. Most of this disappears the moment the app is removed.
public struct Fingerprint: Sendable, Codable {
    public let app: AppBundle
    /// The app's own ID plus those of its helpers and extensions.
    public var ids: Set<String>
    public var groups: Set<String>
    public var names: Set<String>
    public var executables: Set<String>
    public var receipts: [PackageReceipt]
    public var cask: Cask?

    public init(app: AppBundle, receipts: [PackageReceipt] = [], cask: Cask? = nil, readingBundle: Bool = true) {
        self.app = app
        self.receipts = receipts
        self.cask = cask
        ids = Set([app.bundleID].compactMap { $0?.lowercased() })
        groups = Set(app.appGroups.map { $0.lowercased() })
        names = Self.useful(app.allNames)
        executables = Self.useful([app.executable?.lowercased()].compactMap { $0 })
        if readingBundle { addEmbeddedBundles() }
        ids = ids.filter { $0.contains(".") && !$0.hasPrefix("com.apple.") }
        groups = groups.filter { !SafetyPolicy.isProtected($0) }
    }

    /// Takes the full snapshot from disk.
    public static func capture(_ app: AppBundle, homebrew: Homebrew) -> Fingerprint {
        Fingerprint(app: app, receipts: PackageReceipt.receipts(forAppAt: app.path, bundleID: app.bundleID),
                    cask: homebrew.cask(for: app))
    }

    /// The part of the ID that names the developer, such as "com.example".
    var vendor: String? { app.bundleID.flatMap(Self.vendor(of:)) }

    static func vendor(of id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        let count = sharedHosts.contains(parts.prefix(2).joined(separator: ".")) ? 3 : 2
        guard parts.count > count else { return nil }
        return parts.prefix(count).joined(separator: ".")
    }

    private mutating func addEmbeddedBundles() {
        guard let enumerator = FileManager.default.enumerator(atPath: app.path + "/Contents") else { return }
        var visited = 0
        while let relative = enumerator.nextObject() as? String {
            visited += 1
            if visited > 60_000 { break }
            let name = relative.lastComponent
            if name.hasSuffix(".lproj") || name == "node_modules" || name == "_CodeSignature" {
                enumerator.skipDescendants()
                continue
            }
            guard [".app", ".appex", ".xpc", ".systemextension"].contains(where: name.hasSuffix),
                  let info = AppBundle.infoDictionary(at: app.path + "/Contents/" + relative),
                  let id = (info["CFBundleIdentifier"] as? String)?.lowercased(),
                  !Self.sharedComponents.contains(where: id.hasPrefix)
            else { continue }
            // Code inside a framework is often third-party, so it must share the
            // app's own developer prefix.
            if relative.contains(".framework/"), Self.vendor(of: id) != vendor { continue }
            ids.insert(id)
            if let executable = info["CFBundleExecutable"] as? String {
                executables.formUnion(Self.useful([executable.lowercased()]))
            }
            groups.formUnion(AppBundle.signature(at: app.path + "/Contents/" + relative).appGroups.map { $0.lowercased() })
        }
    }

    static func useful(_ names: some Sequence<String>) -> Set<String> {
        Set(names.filter { $0.count >= 3 && !genericNames.contains($0) && !SafetyPolicy.isProtected($0) })
    }

    /// Components many unrelated apps ship. Their files must not be blamed on one app.
    private static let sharedComponents = [
        "org.sparkle-project.", "com.github.squirrel", "com.github.electron", "com.electron.", "org.qt-project.",
        "org.chromium.", "org.cef.", "com.google.keystone", "com.crashlytics.", "io.sentry",
    ]
    private static let sharedHosts: Set<String> = [
        "com.github", "io.github", "com.gitlab", "io.gitlab", "net.sourceforge", "com.googlecode", "com.herokuapp",
        "app.vercel", "dev.pages", "com.blogspot", "com.wordpress",
    ]
    private static let genericNames: Set<String> = [
        "agent", "app", "application", "browser", "cache", "caches", "client", "code cache", "common", "config", "data",
        "desktop", "electron", "framework", "helper", "installer", "java", "launcher", "library", "logs", "main", "node",
        "plugins", "python", "server", "service", "settings", "setup", "shared", "support", "temp", "tmp", "tools",
        "uninstall", "uninstaller", "update", "updater", "user", "users", "viewer", "webkit",
    ]
}
