import Foundation

/// Remembers apps that are gone but whose leftovers have not been dealt with.
///
/// Once Homebrew deletes an app, nothing on disk says which files were its own.
/// Without this, leaving the review screen would strand them for good.
public struct UnfinishedStore: Sendable {
    let folder: String

    public init(layout: SystemLayout) { folder = layout.siphonSupport }

    private var file: String { folder + "/Unfinished.json" }

    private func load() -> [Fingerprint] {
        FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode([Fingerprint].self, from: $0) } ?? []
    }

    private func write(_ entries: [Fingerprint]) {
        if entries.isEmpty {
            try? FileManager.default.removeItem(atPath: file)
            return
        }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(entries).write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    /// Entries whose app is really gone. A cancelled uninstall or a reinstalled
    /// app is skipped, because its files are in use.
    public func all() -> [Fingerprint] { load().filter { FileIdentity(path: $0.app.path) == nil } }

    public func save(_ fingerprint: Fingerprint) {
        write(load().filter { $0.app.path != fingerprint.app.path } + [fingerprint])
    }

    public func remove(_ app: AppBundle) { write(load().filter { $0.app.path != app.path }) }
}
