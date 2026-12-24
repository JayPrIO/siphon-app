import Foundation

/// What a .pkg installer recorded about the files it put on disk. Receipts can
/// be out of date, so they are only ever supporting evidence.
public struct PackageReceipt: Sendable, Hashable, Codable {
    public let id: String
    public let paths: [String]

    public init(id: String, paths: [String]) {
        self.id = id
        self.paths = paths
    }

    public static func receipts(forAppAt path: String, bundleID: String?) -> [PackageReceipt] {
        let pkgutil = "/usr/sbin/pkgutil"
        var ids = Set(ProcessRunner.run(pkgutil, ["--file-info", path]).stdout.split(separator: "\n")
            .filter { $0.hasPrefix("pkgid: ") }.map { String($0.dropFirst(7)) })
        if let bundleID {
            ids.formUnion(ProcessRunner.run(pkgutil, ["--pkgs"]).stdout.split(separator: "\n").map(String.init)
                .filter { $0 == bundleID || $0.hasPrefix(bundleID + ".") })
        }
        return ids.filter { !$0.hasPrefix("com.apple.") }.sorted().map { id in
            let info = ProcessRunner.run(pkgutil, ["--pkg-info-plist", id]).stdout
            let plist = try? PropertyListSerialization.propertyList(from: Data(info.utf8), format: nil) as? [String: Any]
            let location = (plist?["install-location"] as? String ?? "").trimmingCharacters(in: ["/"])
            let prefix = location.isEmpty ? "/" : "/" + location + "/"
            let files = ProcessRunner.run(pkgutil, ["--files", id]).stdout.split(separator: "\n")
            return PackageReceipt(id: id, paths: files.map { prefix + $0 })
        }
    }
}
