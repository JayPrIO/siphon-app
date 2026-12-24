import Foundation

/// The last gate before anything is removed. It does not trust the scanner:
/// every path is checked again from scratch at the moment of removal.
public struct SafetyPolicy: Sendable {
    public enum Violation: Error, Equatable, LocalizedError {
        case malformedPath, throughSymlink, missing, outsideAllowedFolders
        case protectedFolder, protectedName(String), wrongKind, notAnApp, systemApp, siphonItself

        public var errorDescription: String? {
            switch self {
            case .malformedPath: "The path is not valid."
            case .throughSymlink: "The path passes through a symbolic link."
            case .missing: "The item no longer exists."
            case .outsideAllowedFolders: "The item is outside the folders Siphon may clean."
            case .protectedFolder: "The folder is needed by macOS or by other apps."
            case .protectedName(let name): "“\(name)” belongs to macOS."
            case .wrongKind: "The item is not the kind of file expected here."
            case .notAnApp: "The item is not an app in an Applications folder."
            case .systemApp: "The app is part of macOS."
            case .siphonItself: "Siphon does not remove itself."
            }
        }
    }

    public let layout: SystemLayout
    public let locations: [ScanLocation]
    /// Deepest a leftover may sit below its scan location.
    static let maximumDepth = 3

    public init(layout: SystemLayout) {
        self.layout = layout
        self.locations = ScanLocation.all(in: layout)
    }

    /// Checks a file or folder that an app left behind.
    public func validateLeftover(_ path: String) throws(Violation) {
        let info = try validateShape(path)
        try validateLeftover(path, mode: info.st_mode)
    }

    /// Checks a place that a removed leftover is about to be put back into.
    public func validateRestore(_ path: String) throws(Violation) {
        try validateSpelling(path)
        if path.hasSuffix(".app"), layout.applicationFolders.contains(where: { path.isInside($0) }) {
            guard Self.isResolved(path.parentPath) else { throw .throughSymlink }
            return
        }
        try validateLeftover(path, mode: nil)
        guard let location = location(containing: path), Self.isResolved(location.path) else { throw .throughSymlink }
        // Missing folders in between are recreated, but existing ones must be real.
        var parent = path.parentPath
        while parent != location.path {
            var info = stat()
            if lstat(parent, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { throw .throughSymlink }
            parent = parent.parentPath
        }
    }

    private func validateLeftover(_ path: String, mode: mode_t?) throws(Violation) {

        // Never a scan location itself, nor any folder that contains one.
        if locations.contains(where: { $0.path == path || $0.path.isInside(path) }) {
            throw .protectedFolder
        }
        // The most specific location decides which rules apply.
        guard let location = location(containing: path) else { throw .outsideAllowedFolders }

        let components = path.dropFirst(location.path.count + 1).split(separator: "/").map(String.init)
        guard let first = components.first, components.count <= Self.maximumDepth else {
            throw .outsideAllowedFolders
        }
        for component in components where Self.isProtected(component) {
            throw .protectedName(component)
        }
        if components.contains(where: { $0.lowercased().contains(SystemLayout.siphonBundleID) }) {
            throw .siphonItself
        }

        let isSymlink = mode.map { $0 & S_IFMT == S_IFLNK } ?? true // unknown while restoring
        switch location.rule {
        case .any: break
        case .symlinksOnly: guard isSymlink, components.count == 1 else { throw .wrongKind }
        case .hiddenOnly:
            guard first.hasPrefix("."), components.count == 1 else { throw .outsideAllowedFolders }
            if Self.protectedDotFiles.contains(first.lowercased()) || first.lowercased().hasPrefix(".zsh")
                || first.lowercased().hasPrefix(".bash") || first.lowercased().hasPrefix(".git") {
                throw .protectedName(first)
            }
        }
        if location.path == layout.system("/Library"), Self.stockLibraryFolders.contains(first.lowercased()) {
            throw .protectedFolder
        }
        if location.path == layout.system("/opt"), ["homebrew", "local"].contains(first.lowercased()) {
            throw .protectedFolder
        }
    }

    /// Checks an app bundle.
    public func validateApp(_ path: String) throws(Violation) {
        let info = try validateShape(path)
        guard path.hasSuffix(".app"), info.st_mode & S_IFMT == S_IFDIR,
              let folder = layout.applicationFolders.first(where: { path.isInside($0) }),
              // An app nested in another bundle is part of that bundle.
              !path.dropFirst(folder.count).dropLast(4).contains(".app/")
        else { throw .notAnApp }
        if info.st_flags & UInt32(SF_RESTRICTED) != 0 { throw .systemApp }
        if AppBundle.infoDictionary(at: path)?["CFBundleIdentifier"] as? String == SystemLayout.siphonBundleID {
            throw .siphonItself
        }
    }

    func location(containing path: String) -> ScanLocation? {
        locations.filter { path.isInside($0.path) }.max { $0.path.count < $1.path.count }
    }

    private static func isResolved(_ path: String) -> Bool { SystemLayout.realPath(path) == path }

    private func validateSpelling(_ path: String) throws(Violation) {
        guard path.hasPrefix("/"), path.count > 1, !path.hasSuffix("/"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              !path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                  .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { throw .malformedPath }
    }

    private func validateShape(_ path: String) throws(Violation) -> stat {
        try validateSpelling(path)
        var info = stat()
        guard lstat(path, &info) == 0 else { throw .missing }
        // The parent must already be fully resolved, so a swapped-in symlink
        // cannot redirect a removal somewhere else.
        guard Self.isResolved(path.parentPath) else { throw .throughSymlink }
        return info
    }

    /// True for names that belong to macOS, whatever folder they are in.
    public static func isProtected(_ name: String) -> Bool {
        let name = name.lowercased()
        return name == "com.apple" || name.hasPrefix("com.apple.") || name.contains(".com.apple.")
            || name.hasPrefix(".globalpreferences") || protectedNames.contains(name)
    }

    private static let protectedNames: Set<String> = [
        ".ds_store", ".localized", "accounts", "addressbook", "animoji", "app store", "apple", "appstore",
        "audio", "automator", "byhost", "callhistorydb", "callhistorytransactions", "clouddocs", "clipboardhistory",
        "cloudkit", "contacts", "coreservices", "crashreporter", "default.store", "diagnosticreports", "differentialprivacy",
        "diskimages", "dock", "facetime", "familycircle", "fileprovider", "finder", "geoservices", "icdd", "icloud",
        "identityservices", "keychains", "knowledge", "loginwindow.plist", "mail", "messages", "mobile documents",
        "mobilesync", "networkserviceproxy", "passkit", "photos", "preferences", "safari", "sharedfilelist", "siri",
        "stickies", "syncservices", "systempreferences", "trustedpeershelper", "videosubscriptionsd",
    ]

    private static let protectedDotFiles: Set<String> = [
        ".cfusertextencoding", ".ds_store", ".trash", ".ssh", ".gnupg", ".config", ".cache", ".local", ".profile",
        ".netrc", ".aws", ".kube", ".npmrc", ".viminfo", ".vimrc", ".vim", ".lesshst", ".swiftpm", ".password-store",
    ]

    private static let stockLibraryFolders: Set<String> = [
        "apple", "application support", "audio", "bluetooth", "caches", "colorpickers", "colorsync", "components",
        "compositions", "contextual menu items", "coreanalytics", "coremediaio", "desktop pictures", "developer",
        "directoryservices", "documentation", "driverextensions", "extensions", "filesystems", "fonts", "frameworks",
        "gpubundles", "graphics", "image capture", "input methods", "installersandboxes", "internet plug-ins", "java",
        "keyboard layouts", "keychains", "launchagents", "launchdaemons", "logs", "modem scripts", "opendirectory",
        "ostrace", "packages", "perl", "preferencepanes", "preferences", "printers", "privilegedhelpertools", "python",
        "quicklook", "quicktime", "receipts", "ruby", "sandbox", "screen savers", "scriptingadditions", "scripts",
        "security", "services", "snapshots", "speech", "spotlight", "staged extensions", "stagedextensions",
        "startupitems", "systemextensions", "systemmigration", "systemprofiler", "tcl", "trial", "updates",
        "user pictures", "user template", "video", "webserver", "widgets",
    ]
}
