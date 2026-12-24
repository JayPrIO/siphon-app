import Foundation

/// Where everything lives. Tests point this at a fake file tree, so no code
/// outside this type may hard-code a home or system path.
public struct SystemLayout: Sendable {
    /// Canonical home folder, with symlinks resolved.
    public let home: String
    /// Prefix for system paths: empty on a real Mac, a temporary folder in tests.
    public let root: String
    /// The per-user cache and temporary folders under /private/var/folders.
    public let darwinUserDirectories: [String]

    public init(home: String, root: String = "", darwinUserDirectories: [String] = []) {
        self.home = Self.canonical(home)
        self.root = root.isEmpty ? "" : Self.canonical(root)
        self.darwinUserDirectories = darwinUserDirectories.map(Self.canonical)
    }

    public static let current = SystemLayout(
        home: NSHomeDirectory(),
        darwinUserDirectories: [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR].compactMap(Self.confstrPath)
    )

    public func system(_ path: String) -> String { root + path }
    public func library(_ path: String) -> String { home + "/Library/" + path }

    public var applicationFolders: [String] { [system("/Applications"), home + "/Applications"] }
    public var siphonSupport: String { library("Application Support/\(Self.siphonBundleID)") }
    public static let siphonBundleID = "io.jaypr.siphon"

    /// Resolves symlinks, or returns the path unchanged if it does not exist.
    public static func canonical(_ path: String) -> String { realPath(path) ?? path }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func confstrPath(_ name: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(name, &buffer, buffer.count)
        guard length > 1, length <= buffer.count else { return nil }
        return String(decoding: buffer[..<(length - 1)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

extension String {
    var lastComponent: String { (self as NSString).lastPathComponent }
    var parentPath: String { (self as NSString).deletingLastPathComponent }
    func isInside(_ folder: String) -> Bool { hasPrefix(folder + "/") }
}
