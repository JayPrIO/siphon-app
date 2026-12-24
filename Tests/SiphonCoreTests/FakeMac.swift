import Foundation
@testable import SiphonCore

/// A throwaway file tree that looks like a Mac. Nothing here touches real data.
final class FakeMac: Sendable {
    let base: String
    let layout: SystemLayout

    init() throws {
        base = SystemLayout.canonical(NSTemporaryDirectory()) + "/siphon-tests-" + UUID().uuidString
        for folder in ["root/Applications", "root/Library", "root/Users/me/Library", "root/opt", "var/C", "trash"] {
            try FileManager.default.createDirectory(atPath: base + "/" + folder, withIntermediateDirectories: true)
        }
        layout = SystemLayout(home: base + "/root/Users/me", root: base + "/root", darwinUserDirectories: [base + "/var/C"])
        for location in ScanLocation.all(in: layout) {
            try FileManager.default.createDirectory(atPath: location.path, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(atPath: base) }

    var home: String { layout.home }
    var trash: String { base + "/trash" }

    @discardableResult
    func file(_ path: String, _ text: String = "x") throws -> String {
        try FileManager.default.createDirectory(atPath: path.parentPath, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    @discardableResult
    func folder(_ path: String) throws -> String {
        try file(path + "/content.txt")
        return path
    }

    @discardableResult
    func plist(_ path: String, _ content: [String: Any]) throws -> String {
        try FileManager.default.createDirectory(atPath: path.parentPath, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: path))
        return path
    }

    @discardableResult
    func app(_ name: String, id: String, inside folder: String? = nil) throws -> String {
        let path = (folder ?? layout.system("/Applications")) + "/\(name).app"
        try plist(path + "/Contents/Info.plist", ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name])
        try file(path + "/Contents/MacOS/\(name)")
        return path
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
}
