import Foundation

/// A folder whose contents may belong to an app. This list is also the
/// allowlist for removal: nothing outside it can ever be deleted as a leftover.
public struct ScanLocation: Sendable, Hashable {
    public enum Category: String, Sendable, CaseIterable, Codable {
        case application = "Application"
        case support = "App data"
        case preferences = "Preferences"
        case caches = "Caches"
        case containers = "Containers"
        case logs = "Logs and crash reports"
        case background = "Background items"
        case plugins = "Plug-ins"
        case other = "Other"
    }

    public enum Rule: Sendable {
        /// Any entry may be matched.
        case any
        /// Only symlinks, such as command line tools linked into an app.
        case symlinksOnly
        /// Only hidden entries, for dot-folders in the home folder.
        case hiddenOnly
    }

    public let path: String
    public let category: Category
    public let rule: Rule

    init(_ path: String, _ category: Category, _ rule: Rule = .any) {
        self.path = path
        self.category = category
        self.rule = rule
    }

    public static func all(in layout: SystemLayout) -> [ScanLocation] {
        let shared: [(String, Category)] = [
            ("Application Support", .support),
            ("Application Support/CrashReporter", .logs),
            ("Caches", .caches),
            ("Preferences", .preferences),
            ("Preferences/ByHost", .preferences),
            ("Logs", .logs),
            ("Logs/DiagnosticReports", .logs),
            ("LaunchAgents", .background),
            ("Receipts", .other),
            ("Internet Plug-Ins", .plugins),
            ("PreferencePanes", .plugins),
            ("QuickLook", .plugins),
            ("Spotlight", .plugins),
            ("Screen Savers", .plugins),
            ("Input Methods", .plugins),
            ("Services", .plugins),
            ("Audio/Plug-Ins/Components", .plugins),
            ("Audio/Plug-Ins/HAL", .plugins),
            ("Audio/Plug-Ins/VST", .plugins),
            ("Audio/Plug-Ins/VST3", .plugins),
        ]
        let userOnly: [(String, Category)] = [
            ("Containers", .containers),
            ("Group Containers", .containers),
            ("Application Scripts", .containers),
            ("HTTPStorages", .caches),
            ("WebKit", .caches),
            ("Cookies", .caches),
            ("Saved Application State", .preferences),
            (recentDocuments, .preferences),
        ]
        let systemOnly: [(String, Category)] = [
            ("LaunchDaemons", .background),
            ("PrivilegedHelperTools", .background),
            ("Extensions", .plugins),
        ]

        var result = (shared + userOnly).map { ScanLocation(layout.library($0.0), $0.1) }
        result += (shared + systemOnly).map { ScanLocation(layout.system("/Library/" + $0.0), $0.1) }
        result += [
            ScanLocation(layout.system("/Library"), .other),
            ScanLocation(layout.system("/Users/Shared"), .other),
            ScanLocation(layout.system("/opt"), .other),
            ScanLocation(layout.system("/usr/local/bin"), .other, .symlinksOnly),
            ScanLocation(layout.home + "/.config", .preferences),
            ScanLocation(layout.home + "/.cache", .caches),
            ScanLocation(layout.home + "/.local/share", .support),
            ScanLocation(layout.home + "/.local/state", .support),
            ScanLocation(layout.home, .support, .hiddenOnly),
        ]
        result += layout.darwinUserDirectories.map { ScanLocation($0, .caches) }
        return result
    }

    static let recentDocuments =
        "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
}
