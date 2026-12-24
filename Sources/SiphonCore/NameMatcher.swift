import Foundation

/// Decides whether a file name points to one particular app.
struct NameMatcher: Sendable {
    let print: Fingerprint
    private let compactNames: Set<String>

    init(_ fingerprint: Fingerprint) {
        print = fingerprint
        compactNames = Set(fingerprint.names.map(Self.compact))
    }

    /// Exact links between a file name and the app: its ID, group or crash logs.
    func strongMatch(_ rawName: String) -> Evidence? {
        let raw = rawName.lowercased()
        if print.groups.contains(raw) {
            return Evidence(kind: .appGroup, confidence: .certain, reason: "The app's own shared container", specificity: raw.count)
        }
        var name = Self.strip(raw)
        if let team = print.app.teamID?.lowercased(), name.hasPrefix(team + ".") { name = String(name.dropFirst(team.count + 1)) }
        if name.hasPrefix("group.") { name = String(name.dropFirst(6)) }

        var best: Evidence?
        for id in print.ids {
            let isExact = name == id
            let isChild = name.hasPrefix(id + ".") && id.split(separator: ".").count >= 3
            guard isExact || isChild, id.count > (best?.specificity ?? 0) else { continue }
            best = Evidence(kind: .bundleID, confidence: .certain,
                            reason: id == print.app.bundleID?.lowercased() ? (isExact ? "Named after the app's ID" : "Starts with the app's ID")
                                : "Belongs to a part of the app, \(id)", specificity: id.count)
        }
        return best
    }

    func crashMatch(_ rawName: String) -> Evidence? {
        guard let process = Self.crashedProcess(rawName.lowercased()), print.executables.contains(process) else { return nil }
        return Evidence(kind: .crashReport, confidence: .certain, reason: "A crash report from this app")
    }

    func nameMatch(_ rawName: String) -> Evidence? {
        let name = Self.strip(rawName.lowercased())
        if print.names.contains(name) || compactNames.contains(Self.compact(name)) {
            return Evidence(kind: .name, confidence: .likely, reason: "Has the same name as the app")
        }
        return nil
    }

    func vendorMatch(_ rawName: String) -> Evidence? {
        guard let vendor = print.vendor else { return nil }
        let name = Self.strip(rawName.lowercased())
        if name.hasPrefix(vendor + ".") || name.hasPrefix("group." + vendor + ".") {
            return Evidence(kind: .vendor, confidence: .likely, reason: "From the same developer, \(vendor)")
        }
        if isVendorFolder(rawName) {
            return Evidence(kind: .vendor, confidence: .likely, reason: "Named after the app's developer")
        }
        return nil
    }

    func partialMatch(_ rawName: String) -> Evidence? {
        let name = Self.compact(rawName.lowercased())
        guard let match = compactNames.first(where: { $0.count >= 5 && name.contains($0) }) else { return nil }
        return Evidence(kind: .partialName, confidence: .possible, reason: "The name contains “\(match)”")
    }

    func isVendorFolder(_ rawName: String) -> Bool {
        guard let word = print.vendor?.split(separator: ".").last, word.count >= 4 else { return false }
        return rawName.lowercased() == word
    }

    static func compact(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
    }

    /// Removes the endings macOS adds around an app's ID.
    static func strip(_ name: String) -> String {
        var name = name
        for suffix in [".plist", ".savedstate", ".binarycookies", ".sfl", ".sfl2", ".sfl3", ".sfl4", ".lockfile"]
        where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        // ByHost preferences end in a hardware UUID.
        if let range = name.range(of: #"\.[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$"#, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }

    /// "example-2026-12-24-160627.ips" and "example_<uuid>.plist" both give "example".
    static func crashedProcess(_ name: String) -> String? {
        for pattern in [#"[-_]\d{4}-\d{2}-\d{2}.*\.(ips|crash|diag|hang|spin)$"#, #"_[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}\.plist$"#] {
            if let range = name.range(of: pattern, options: .regularExpression) { return String(name[..<range.lowerBound]) }
        }
        return nil
    }
}
