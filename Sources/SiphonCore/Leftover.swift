import Foundation

public enum Confidence: Int, Sendable, Comparable, Codable, CaseIterable {
    case possible, likely, certain
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// One reason to think a file belongs to an app.
public struct Evidence: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case bundleID, appGroup, launchJob, symlink, crashReport, receipt, cask, name, vendor, partialName }
    public let kind: Kind
    public let confidence: Confidence
    /// Shown to the user, so it reads as a plain sentence fragment.
    public let reason: String
    /// Longer ID matches win when two apps both match a file.
    var specificity = 0
}

public struct FileIdentity: Sendable, Hashable, Codable {
    let device: Int32
    let inode: UInt64

    public init?(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
    }
}

public struct Leftover: Sendable, Identifiable, Hashable {
    public let path: String
    public let category: ScanLocation.Category
    public let evidence: [Evidence]
    public let confidence: Confidence
    /// Another installed app appears to use this too.
    public let isShared: Bool
    /// The item may hold documents the user created.
    public let mayHoldDocuments: Bool
    public let needsAdmin: Bool
    public let identity: FileIdentity
    public var id: String { path }

    /// Only certain, unshared items without documents are ticked for the user.
    public var isPreselected: Bool { confidence == .certain && !isShared && !mayHoldDocuments }
}

public struct ScanResult: Sendable {
    public var leftovers: [Leftover]
    /// Folders macOS would not let Siphon read, usually for lack of Full Disk Access.
    public var unreadable: [String]
}

public enum FileAccess {
    /// Whether moving an item needs an administrator.
    public static func needsAdmin(_ path: String) -> Bool {
        var info = stat(), parent = stat()
        guard lstat(path, &info) == 0, lstat(path.parentPath, &parent) == 0 else { return false }
        if isForbidden(path.parentPath) { return true }
        // In a sticky folder such as /Users/Shared only the owner may move an item.
        if parent.st_mode & S_ISVTX != 0, info.st_uid != getuid(), parent.st_uid != getuid() { return true }
        // Moving a folder to a new parent rewrites the folder itself.
        return info.st_mode & S_IFMT == S_IFDIR && isForbidden(path)
    }

    /// True when file permissions block writing. macOS privacy protection fails
    /// with EPERM instead, and an administrator password would not help there.
    private static func isForbidden(_ path: String) -> Bool { access(path, W_OK) != 0 && errno == EACCES }

    /// Space used on disk. Symlinks are counted, never followed.
    public static func size(of path: String) -> Int64 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        guard info.st_mode & S_IFMT == S_IFDIR else { return Int64(info.st_blocks) * 512 }
        guard let copy = strdup(path) else { return 0 }
        defer { free(copy) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [copy, nil]
        guard let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(stream) }
        var total: Int64 = 0
        while let entry = fts_read(stream) {
            if entry.pointee.fts_info == FTS_DP { continue }
            if let details = entry.pointee.fts_statp { total += Int64(details.pointee.st_blocks) * 512 }
        }
        return total
    }
}
