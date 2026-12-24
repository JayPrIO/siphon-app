import Foundation

/// Finds the files an app has left around the Mac, with a reason for each one.
/// It only reads; removal is a separate step with its own checks.
public struct LeftoverScanner: Sendable {
    let layout: SystemLayout
    let policy: SafetyPolicy

    public init(layout: SystemLayout) {
        self.layout = layout
        policy = SafetyPolicy(layout: layout)
    }

    /// Folders that hold one entry per app, so they are searched one level down.
    private static let sharedParents: Set<String> = ["com.plausiblelabs.crashreporter.data", "sentrycrash", "sentry"]

    public func scan(_ fingerprint: Fingerprint, installed: AppInventory) -> ScanResult {
        let matcher = NameMatcher(fingerprint)
        let others = installed.apps.filter { $0.path != fingerprint.app.path }
            .map { NameMatcher(Fingerprint(app: $0, readingBundle: false)) }
        let vendorHasOtherApps = fingerprint.vendor.map { vendor in others.contains { $0.print.vendor == vendor } } ?? false

        var found: [String: [Evidence]] = [:]
        var shared: Set<String> = []
        var unreadable: [String] = []

        func consider(_ path: String, _ evidence: Evidence?) {
            guard let evidence else { return }
            let name = path.lastComponent
            for other in others {
                if let theirs = other.strongMatch(name) {
                    let ours = evidence.kind == .bundleID || evidence.kind == .appGroup ? evidence.specificity : 0
                    if theirs.specificity > ours, evidence.kind != .launchJob { return } // clearly the other app's file
                    shared.insert(path)
                } else if evidence.confidence != .certain || evidence.kind == .crashReport,
                          other.nameMatch(name) != nil || other.crashMatch(name) != nil {
                    shared.insert(path)
                }
            }
            if evidence.kind == .vendor, vendorHasOtherApps { shared.insert(path) }
            if !found[path, default: []].contains(where: { $0.kind == evidence.kind }) {
                found[path, default: []].append(evidence)
            }
        }

        for location in policy.locations {
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: location.path) } catch {
                if FileManager.default.fileExists(atPath: location.path) { unreadable.append(location.path) }
                continue
            }
            for name in names where !SafetyPolicy.isProtected(name) {
                let path = location.path + "/" + name
                switch location.rule {
                case .symlinksOnly:
                    if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
                       target.isInside(fingerprint.app.path) {
                        consider(path, Evidence(kind: .symlink, confidence: .certain, reason: "A command that opens this app"))
                    }
                case .hiddenOnly:
                    if name.hasPrefix("."), let match = matcher.nameMatch(String(name.dropFirst())) {
                        consider(path, Evidence(kind: .partialName, confidence: .possible, reason: match.reason))
                    }
                case .any:
                    // Top-level system folders and temporary folders hold too much
                    // unrelated material for loose matching.
                    let isBroad = [layout.system("/Library"), layout.system("/opt")].contains(location.path)
                        || layout.darwinUserDirectories.contains(location.path)
                    let exact = matcher.strongMatch(name) ?? matcher.crashMatch(name) ?? matcher.nameMatch(name)
                    let isVendorFolder = matcher.isVendorFolder(name)
                    // Look inside a developer's folder, and list its contents one by one.
                    if exact == nil, location.category != .containers,
                       isVendorFolder || Self.sharedParents.contains(name.lowercased()),
                       let children = try? FileManager.default.contentsOfDirectory(atPath: path), !children.isEmpty {
                        for child in children {
                            consider(path + "/" + child, matcher.strongMatch(child) ?? matcher.nameMatch(child)
                                ?? (isVendorFolder ? Evidence(kind: .vendor, confidence: .likely, reason: "Inside the developer's folder") : nil))
                        }
                        continue
                    }
                    consider(path, exact ?? (isBroad ? nil : matcher.vendorMatch(name) ?? matcher.partialMatch(name)))
                }
            }
        }

        addLaunchJobs(fingerprint, consider)
        addReceipts(fingerprint, consider)
        addCaskPaths(fingerprint, consider)
        addCaskDownloads(fingerprint, consider)

        var leftovers = found.compactMap { path, evidence in
            makeLeftover(path, evidence: evidence, isShared: shared.contains(path))
        }
        leftovers = removeOverlaps(leftovers)
        leftovers.sort { ($0.confidence.rawValue, $1.path) > ($1.confidence.rawValue, $0.path) }
        return ScanResult(leftovers: leftovers, unreadable: unreadable)
    }

    private func addLaunchJobs(_ print: Fingerprint, _ consider: (String, Evidence?) -> Void) {
        for job in LaunchJob.all(in: layout) {
            if job.program?.isInside(print.app.path) == true {
                consider(job.path, Evidence(kind: .launchJob, confidence: .certain, reason: "Starts a program inside the app"))
            } else if let labels = print.cask?.launchLabels, labels.contains(where: { fnmatch($0, job.label, 0) == 0 }) {
                consider(job.path, Evidence(kind: .cask, confidence: .likely, reason: "Homebrew lists this background item"))
            }
        }
    }

    private func addReceipts(_ print: Fingerprint, _ consider: (String, Evidence?) -> Void) {
        for receipt in print.receipts {
            var candidates: Set<String> = []
            for recorded in receipt.paths {
                let path = layout.system(recorded)
                guard let location = policy.location(containing: path),
                      let first = path.dropFirst(location.path.count + 1).split(separator: "/").first else { continue }
                candidates.insert(location.path + "/" + first)
            }
            for path in candidates {
                consider(path, Evidence(kind: .receipt, confidence: .likely, reason: "Installed by the package \(receipt.id)"))
            }
        }
    }

    private func addCaskPaths(_ print: Fingerprint, _ consider: (String, Evidence?) -> Void) {
        for pattern in print.cask?.paths ?? [] {
            let full: String
            if pattern.hasPrefix("~/") { full = layout.home + pattern.dropFirst(1) }
            else if pattern.hasPrefix("/") { full = layout.system(pattern) }
            else { continue }
            for path in Self.expand(full) where path != print.app.path {
                consider(path, Evidence(kind: .cask, confidence: .likely, reason: "Homebrew lists this as part of the app"))
            }
        }
    }

    /// Homebrew keeps the installer it downloaded, as a link to the real file.
    private func addCaskDownloads(_ print: Fingerprint, _ consider: (String, Evidence?) -> Void) {
        guard let cask = print.cask else { return }
        let cache = layout.library("Caches/Homebrew")
        let evidence = Evidence(kind: .cask, confidence: .certain, reason: "Homebrew's downloaded copy of this app")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: cache + "/Cask")) ?? [] where name.hasPrefix(cask.token + "--") {
            let link = cache + "/Cask/" + name
            consider(link, evidence)
            if let target = SystemLayout.realPath(link), target.parentPath == cache + "/downloads" { consider(target, evidence) }
        }
    }

    static func expand(_ pattern: String) -> [String] {
        var result = glob_t()
        defer { globfree(&result) }
        guard glob(pattern, 0, nil, &result) == 0 else { return [] }
        return (0..<Int(result.gl_pathc)).compactMap { result.gl_pathv[$0].map { String(cString: $0) } }
    }

    private func makeLeftover(_ path: String, evidence: [Evidence], isShared: Bool) -> Leftover? {
        guard (try? policy.validateLeftover(path)) != nil, let identity = FileIdentity(path: path),
              let location = policy.location(containing: path) else { return nil }
        var confidence = evidence.map(\.confidence).max() ?? .possible
        // Two independent sources that agree are as good as an exact match.
        let kinds = Set(evidence.map(\.kind))
        if confidence == .likely, kinds.contains(.name), !kinds.isDisjoint(with: [.cask, .receipt]) { confidence = .certain }
        if confidence == .likely, kinds.isSuperset(of: [.cask, .receipt]) { confidence = .certain }
        return Leftover(
            path: path, category: location.category, evidence: evidence.sorted { $0.confidence > $1.confidence },
            confidence: confidence, isShared: isShared,
            mayHoldDocuments: location.category == .containers && Self.mayHoldDocuments(path),
            needsAdmin: FileAccess.needsAdmin(path), identity: identity
        )
    }

    /// Sandboxed apps can keep the user's own documents inside their container.
    static func mayHoldDocuments(_ container: String) -> Bool {
        for folder in ["/Data/Documents", "/Documents"] {
            var info = stat()
            guard lstat(container + folder, &info) == 0 else {
                if errno == EPERM || errno == EACCES { return true } // cannot tell, so be careful
                continue
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: container + folder) else { return true }
            if names.contains(where: { $0 != ".DS_Store" && $0 != ".localized" }) { return true }
        }
        return false
    }

    /// Reports either a folder or the matches inside it, never both.
    private func removeOverlaps(_ items: [Leftover]) -> [Leftover] {
        let byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.path, $0) })
        var dropped: Set<String> = []
        for item in items {
            var parent = item.path.parentPath
            while parent.count > 1 {
                if let folder = byPath[parent] {
                    dropped.insert(folder.confidence >= item.confidence && !folder.isShared ? item.path : folder.path)
                }
                parent = parent.parentPath
            }
        }
        return items.filter { !dropped.contains($0.path) }
    }
}

/// A launchd job file.
public struct LaunchJob: Sendable, Hashable {
    public let path: String
    public let label: String
    public let program: String?
    public let isSystemWide: Bool

    public init?(path: String, isSystemWide: Bool) {
        guard path.hasSuffix(".plist"), let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        self.path = path
        self.isSystemWide = isSystemWide
        label = plist["Label"] as? String ?? String(path.lastComponent.dropLast(6))
        program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
    }

    static func all(in layout: SystemLayout) -> [LaunchJob] {
        [(layout.library("LaunchAgents"), false), (layout.system("/Library/LaunchAgents"), false),
         (layout.system("/Library/LaunchDaemons"), true)].flatMap { folder, isSystemWide in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .compactMap { LaunchJob(path: folder + "/" + $0, isSystemWide: isSystemWide) }
        }
    }
}
