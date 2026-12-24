import Foundation

/// Something that can be cleared and that an app or tool will build again.
public struct CacheItem: Sendable, Identifiable, Hashable {
    public enum Group: String, Sendable, CaseIterable {
        case apps = "App caches"
        case logs = "Old logs and crash reports"
        case developer = "Developer caches"
    }
    public let id: String
    public let title: String
    public let detail: String
    public let group: Group
    public let paths: [String]
    public var size: Int64
    /// The app is open, so its cache is left alone.
    public let isInUse: Bool
    public var isPreselected: Bool { group != .developer && !isInUse }
}

public struct RunningApps: Sendable {
    public let ids: Set<String>
    public let names: Set<String>
    public init(ids: some Sequence<String>, names: some Sequence<String>) {
        self.ids = Set(ids.map { $0.lowercased() })
        self.names = Set(names.map { $0.lowercased() })
    }

    func owns(_ folder: String) -> Bool {
        let folder = folder.lowercased()
        return names.contains(folder) || ids.contains { folder == $0 || folder.hasPrefix($0 + ".") || $0.hasPrefix(folder + ".") }
    }
}

/// Clears caches from a fixed list of known-safe shapes. Anything that does not
/// fit one of them is ignored, because some apps keep real data in Caches.
public struct CacheCleaner: Sendable {
    let layout: SystemLayout
    public static let logAge: TimeInterval = 7 * 24 * 3600

    public init(layout: SystemLayout) { self.layout = layout }

    /// Files written by macOS networking and web views, plus downloaded updates.
    private static let systemCacheNames: Set<String> = [
        "Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData", "WebKit", "org.sparkle-project.Sparkle",
    ]
    /// Chromium and Electron rebuild these. "Service Worker" and "IndexedDB"
    /// are left out on purpose: they hold offline data.
    private static let chromiumCacheNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache",
        "GrShaderCache", "ShaderCache", "GPUPersistentCache",
    ]
    private static let browsers: [(folder: String, name: String)] = [
        ("Google/Chrome", "Google Chrome"), ("Chromium", "Chromium"), ("Microsoft Edge", "Microsoft Edge"),
        ("BraveSoftware/Brave-Browser", "Brave Browser"), ("Vivaldi", "Vivaldi"), ("Arc/User Data", "Arc"),
    ]
    private static let developerCaches: [(path: String, title: String, detail: String)] = [
        ("Library/Developer/Xcode/DerivedData", "Xcode build data", "Rebuilt the next time you build. The first build will be slow."),
        ("Library/Developer/Xcode/iOS DeviceSupport", "Xcode device support", "Copied again when you connect a device."),
        ("Library/Developer/CoreSimulator/Caches", "Simulator caches", "Rebuilt when a simulator starts."),
        ("Library/Caches/org.swift.swiftpm", "Swift packages", "Downloaded again when needed."),
        ("Library/Caches/CocoaPods", "CocoaPods", "Downloaded again when needed."),
        ("Library/Caches/Yarn", "Yarn", "Downloaded again when needed."),
        ("Library/Caches/pip", "pip", "Downloaded again when needed."),
        ("Library/Caches/go-build", "Go build cache", "Rebuilt the next time you build."),
        ("Library/Caches/ms-playwright", "Playwright browsers", "Reinstall with “npx playwright install”."),
        (".npm/_cacache", "npm", "Downloaded again when needed."),
        (".gradle/caches", "Gradle", "Downloaded again when needed."),
        (".cargo/registry/cache", "Cargo", "Downloaded again when needed."),
    ]
    private static let logExtensions: Set<String> = ["log", "ips", "crash", "diag", "hang", "spin", "gz"]

    /// True only for paths that match a known-safe shape. Checked when listing
    /// and again right before deleting.
    func isClearable(_ path: String, now: Date = .now) -> Bool {
        var info = stat()
        guard path.hasPrefix(layout.home + "/"), !path.contains("/../"), !path.contains("/./"), !path.contains("//"),
              !path.hasSuffix("/"), lstat(path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT != S_IFLNK, SystemLayout.realPath(path.parentPath) == path.parentPath
        else { return false }
        let relative = String(path.dropFirst(layout.home.count + 1))
        if Self.developerCaches.contains(where: { $0.path == relative }) { return true }

        let parts = relative.split(separator: "/").map(String.init)
        // Crash reports sit in an Apple folder, but old ones are fine to clear.
        let named = parts.dropFirst(parts.starts(with: ["Library", "Logs", "DiagnosticReports"]) ? 3 : 2)
        guard parts.count >= 3, parts[0] == "Library", !named.contains(where: SafetyPolicy.isProtected),
              let name = parts.last else { return false }
        switch parts[1] {
        case "Caches":
            // Some macOS services use plain names such as "familycircled", so only
            // folders named like an app ID count.
            if parts.count == 4, parts[2].split(separator: ".").count >= 3, Self.systemCacheNames.contains(name) { return true }
            if parts.count == 3, name.hasSuffix(".ShipIt") { return true }
            if parts.count == 6, parts[2] == "Firefox", parts[3] == "Profiles", name == "cache2" { return true }
            return Self.chromiumCacheNames.contains(name) && Self.browsers.contains {
                parts.dropFirst(2).dropLast(2).joined(separator: "/") == $0.folder
            }
        case "Application Support":
            guard Self.chromiumCacheNames.contains(name), (4...7).contains(parts.count) else { return false }
            // The neighbours show that this really is a Chromium profile.
            return ["Local Storage", "Preferences"].allSatisfy { FileIdentity(path: path.parentPath + "/" + $0) != nil }
        case "Logs":
            let age = now.timeIntervalSince1970 - TimeInterval(info.st_mtimespec.tv_sec)
            return info.st_mode & S_IFMT == S_IFREG && parts.count <= 5 && age > Self.logAge
                && Self.logExtensions.contains((name as NSString).pathExtension.lowercased())
        default:
            return false
        }
    }

    public func scan(running: RunningApps) -> [CacheItem] {
        var items: [CacheItem] = []
        func add(_ title: String, _ detail: String, _ group: CacheItem.Group, _ paths: [String], inUse: Bool = false) {
            let paths = paths.filter { isClearable($0) }
            guard !paths.isEmpty else { return }
            let size = paths.reduce(0) { $0 + FileAccess.size(of: $1) }
            guard size > 0 else { return }
            items.append(CacheItem(id: group.rawValue + paths[0], title: title, detail: detail, group: group, paths: paths,
                                   size: size, isInUse: inUse || Self.isInUse(title, paths, running)))
        }

        let caches = layout.library("Caches"), support = layout.library("Application Support")
        for name in list(caches) where !SafetyPolicy.isProtected(name) {
            if name.hasSuffix(".ShipIt") {
                add(String(name.dropLast(7)), "Files left over from updating the app.", .apps, [caches + "/" + name],
                    inUse: running.owns(String(name.dropLast(7))))
            } else {
                add(name, "Web and image cache. Downloaded again when needed.", .apps,
                    Self.systemCacheNames.sorted().map { "\(caches)/\(name)/\($0)" }, inUse: running.owns(name))
            }
        }
        for browser in Self.browsers {
            let root = caches + "/" + browser.folder
            let paths = list(root).flatMap { profile in Self.chromiumCacheNames.sorted().map { "\(root)/\(profile)/\($0)" } }
            add(browser.name, "Browsing cache. Passwords, history and tabs are not touched.", .apps, paths,
                inUse: running.owns(browser.name))
        }
        let firefox = caches + "/Firefox/Profiles"
        add("Firefox", "Browsing cache. Passwords, history and tabs are not touched.", .apps,
            list(firefox).map { "\(firefox)/\($0)/cache2" }, inUse: running.owns("firefox"))
        for name in list(support) where !SafetyPolicy.isProtected(name) {
            let root = support + "/" + name
            let profiles = [root] + list(root).filter { $0 == "Default" || $0.hasPrefix("Profile ") || $0 == "Partitions" }.map { root + "/" + $0 }
            add(name, "Web cache. Your data and sign-ins are not touched.", .apps,
                profiles.flatMap { profile in Self.chromiumCacheNames.sorted().map { profile + "/" + $0 } },
                inUse: running.owns(name))
        }

        let logs = layout.library("Logs")
        for name in list(logs) where name == "DiagnosticReports" || !SafetyPolicy.isProtected(name) {
            let root = logs + "/" + name
            let inside = list(root).flatMap { child in [root + "/" + child] + list(root + "/" + child).map { "\(root)/\(child)/\($0)" } }
            add(name == "DiagnosticReports" ? "Crash reports" : name, "Older than a week.", .logs, [root] + inside)
        }
        for cache in Self.developerCaches {
            add(cache.title, cache.detail, .developer, [layout.home + "/" + cache.path])
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Deletes for good. Everything here can be made again, and leaving it in
    /// the Trash would free no space.
    public func clear(_ items: [CacheItem], running: RunningApps) -> (freed: Int64, failures: [RemovalReport.Failure]) {
        var freed: Int64 = 0
        var failures: [RemovalReport.Failure] = []
        for item in items {
            if item.group == .apps, Self.isInUse(item.title, item.paths, running) {
                failures.append(.init(path: item.title, reason: "It is open now, so its cache was left alone."))
                continue
            }
            for path in item.paths where FileIdentity(path: path) != nil {
                guard isClearable(path) else {
                    failures.append(.init(path: path, reason: "It changed since the scan, so it was left alone."))
                    continue
                }
                let size = FileAccess.size(of: path)
                do {
                    try FileManager.default.removeItem(atPath: path)
                    freed += size
                } catch {
                    freed += max(0, size - FileAccess.size(of: path))
                    failures.append(.init(path: path, reason: Remover.explain(error)))
                }
            }
        }
        return (freed, failures)
    }

    private func list(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    /// The same test is used when listing and right before clearing.
    static func isInUse(_ title: String, _ paths: [String], _ running: RunningApps) -> Bool {
        running.owns(title) || paths.contains { path in
            // Chromium keeps SingletonLock beside or above its caches while open.
            isOpen(path) || [path.parentPath, path.parentPath.parentPath, path.parentPath.parentPath.parentPath]
                .contains { FileIdentity(path: $0 + "/SingletonLock") != nil }
        }
    }

    /// Whether any process has a cache database open.
    static func isOpen(_ path: String) -> Bool {
        guard path.hasSuffix("/Cache.db") else { return false }
        var pids = [pid_t](repeating: 0, count: 64)
        let bytes = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, path, 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return bytes > 0
    }
}
