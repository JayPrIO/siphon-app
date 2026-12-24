import Foundation

/// Moves items out of the way. Tests swap in a fake Trash.
public protocol TrashCan: Sendable {
    /// Moves an item to the Trash and returns where it went.
    func moveToTrash(_ path: String) throws -> String
}

public struct SystemTrash: TrashCan {
    public init() {}
    public func moveToTrash(_ path: String) throws -> String {
        var destination: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &destination)
        return destination?.path ?? ""
    }
}

public struct RemovalReport: Sendable {
    public struct Failure: Sendable, Hashable {
        public let path: String
        public let reason: String
        public init(path: String, reason: String) {
            self.path = path
            self.reason = reason
        }
    }
    public var removed: [String] = []
    public var failures: [Failure] = []
    /// Items left alone because they need an administrator.
    public var needsAdmin: [String] = []
    public var recordID: UUID?
    public init() {}
}

/// Removes an app and its leftovers by moving them to the Trash.
public struct Remover: Sendable {
    let policy: SafetyPolicy
    let trash: any TrashCan
    let history: RemovalHistory

    public init(layout: SystemLayout, trash: any TrashCan = SystemTrash()) {
        policy = SafetyPolicy(layout: layout)
        self.trash = trash
        history = RemovalHistory(layout: layout)
    }

    /// - Parameter app: the app to remove first, or nil if it is already gone.
    public func remove(app: AppBundle?, leftovers: [Leftover], name: String,
                       progress: @Sendable (String) -> Void = { _ in }) -> RemovalReport {
        var report = RemovalReport()
        var record = RemovalRecord(name: name)

        // The app goes first. If it cannot be removed, its data stays put too.
        if let app {
            progress(app.path)
            do {
                try policy.validateApp(app.path)
                if FileAccess.needsAdmin(app.path) {
                    // The caller has to get rid of the app first, then come back.
                    report.needsAdmin.append(app.path)
                    return report
                }
                try move(app.path, into: &record, &report)
            } catch {
                report.failures.append(.init(path: app.path, reason: Self.explain(error)))
                return report
            }
        }

        for item in leftovers.sorted(by: { $0.path.count > $1.path.count }) {
            progress(item.path)
            do {
                try policy.validateLeftover(item.path)
                guard FileIdentity(path: item.path) == item.identity else {
                    report.failures.append(.init(path: item.path, reason: "It changed since the scan, so it was left alone."))
                    continue
                }
                if FileAccess.needsAdmin(item.path) {
                    report.needsAdmin.append(item.path)
                    continue
                }
                try move(item.path, into: &record, &report)
                pruneEmptyParents(of: item.path)
            } catch SafetyPolicy.Violation.missing {
                continue // already gone, which is what was wanted
            } catch {
                report.failures.append(.init(path: item.path, reason: Self.explain(error)))
            }
        }
        if !record.items.isEmpty { report.recordID = record.id }
        return report
    }

    /// Saves the record after every move, so a crash halfway through still
    /// leaves a complete list of what can be put back.
    private func move(_ path: String, into record: inout RemovalRecord, _ report: inout RemovalReport) throws {
        let size = FileAccess.size(of: path)
        let destination = try trash.moveToTrash(path)
        record.items.append(.init(original: path, trashed: destination, size: size, identity: FileIdentity(path: destination)))
        report.removed.append(path)
        do { try history.save(record) } catch {
            report.failures.append(.init(path: path, reason: "Moved to the Trash, but the restore record could not be saved."))
        }
    }

    /// Clears developer folders that are now empty. rmdir refuses non-empty ones.
    private func pruneEmptyParents(of path: String) {
        var parent = path.parentPath
        while (try? policy.validateLeftover(parent)) != nil {
            guard rmdir(parent) == 0 else { return }
            parent = parent.parentPath
        }
    }

    static func explain(_ error: any Error) -> String {
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(cocoa.code) {
            return "macOS blocked access. Check Full Disk Access in System Settings."
        }
        return error.localizedDescription
    }
}

public struct RemovalRecord: Codable, Sendable, Identifiable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public let original: String
        public let trashed: String
        public let size: Int64
        public let identity: FileIdentity?
    }
    public let id: UUID
    public let name: String
    public let date: Date
    public var items: [Item]
    /// Moved by Finder on the user's behalf. Only Finder's Put Back returns these.
    public var viaFinder: [String]?

    public init(name: String, date: Date = .now, items: [Item] = [], viaFinder: [String]? = nil) {
        self.viaFinder = viaFinder
        id = UUID()
        self.name = name
        self.date = date
        self.items = items
    }

    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// Past removals, and the way back from them.
public struct RemovalHistory: Sendable {
    let policy: SafetyPolicy
    let folder: String

    public init(layout: SystemLayout) {
        policy = SafetyPolicy(layout: layout)
        folder = layout.siphonSupport + "/History"
    }

    public func save(_ record: RemovalRecord) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: URL(fileURLWithPath: file(record.id)), options: .atomic)
    }

    public func all() -> [RemovalRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasSuffix(".json") }
            .compactMap { FileManager.default.contents(atPath: folder + "/" + $0) }
            .compactMap { try? decoder.decode(RemovalRecord.self, from: $0) }
            .sorted { $0.date > $1.date }
    }

    /// Forgets a record. The files themselves stay in the Trash.
    public func forget(_ record: RemovalRecord) { try? FileManager.default.removeItem(atPath: file(record.id)) }

    /// Items that are still in the Trash and can go back.
    public func restorable(_ record: RemovalRecord) -> [RemovalRecord.Item] {
        record.items.filter { $0.identity != nil && FileIdentity(path: $0.trashed) == $0.identity }
    }

    /// Puts items back where they came from. Never overwrites anything.
    public func restore(_ record: RemovalRecord) -> [RemovalReport.Failure] {
        var failures: [RemovalReport.Failure] = []
        var remaining = record
        for item in record.items {
            do {
                try policy.validateRestore(item.original)
                guard item.identity != nil, FileIdentity(path: item.trashed) == item.identity else {
                    failures.append(.init(path: item.original, reason: "It is no longer in the Trash."))
                    continue
                }
                guard FileIdentity(path: item.original) == nil else {
                    failures.append(.init(path: item.original, reason: "Something else is there now, so it was not replaced."))
                    continue
                }
                try FileManager.default.createDirectory(atPath: item.original.parentPath, withIntermediateDirectories: true)
                try FileManager.default.moveItem(atPath: item.trashed, toPath: item.original)
                remaining.items.removeAll { $0 == item }
            } catch {
                failures.append(.init(path: item.original, reason: Remover.explain(error)))
            }
        }
        if remaining.items.isEmpty { forget(record) } else { try? save(remaining) }
        return failures
    }

    private func file(_ id: UUID) -> String { "\(folder)/\(id.uuidString).json" }
}
