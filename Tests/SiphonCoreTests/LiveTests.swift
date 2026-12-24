import Foundation
import Testing
@testable import SiphonCore

/// Runs a full uninstall on this Mac's real folders and real Trash, using an app
/// made up for the test. Off by default: SIPHON_LIVE=1 Scripts/test.sh --filter Live
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SIPHON_LIVE"] == "1"))
struct LiveTests {
    let layout = SystemLayout.current
    let id = "com.example.throwaway-" + UUID().uuidString.prefix(8).lowercased()

    func exists(_ path: String) -> Bool { FileIdentity(path: path) != nil }

    @Test func uninstallsAndRestoresAThrowawayApp() throws {
        let files = FileManager.default
        let name = "Throwaway " + id.suffix(8)
        let app = layout.home + "/Applications/\(name).app"
        let hadApplications = exists(layout.home + "/Applications")
        let agent = layout.library("LaunchAgents/\(id).plist")
        let data = [layout.library("Application Support/\(id)"), layout.library("Caches/\(id)")]
        let preference = layout.library("Preferences/\(id).plist")
        // A link that points at something precious: only the link may move.
        let link = layout.library("Caches/\(id).link")
        let precious = NSTemporaryDirectory() + "siphon-precious-\(id)"
        let everything = [app, agent, preference, link] + data
        defer { // only ever paths this test made up
            _ = ProcessRunner.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(id)"])
            everything.forEach { try? files.removeItem(atPath: $0) }
            try? files.removeItem(atPath: precious)
            if !hadApplications { rmdir(layout.home + "/Applications") }
        }

        for folder in data + [app + "/Contents/MacOS"] { try files.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: URL(fileURLWithPath: data[0] + "/file"))
        func plist(_ content: [String: Any], _ path: String) throws {
            try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0).write(to: URL(fileURLWithPath: path))
        }
        try plist(["CFBundleIdentifier": id, "CFBundleName": name], app + "/Contents/Info.plist")
        try plist(["a": 1], preference)
        try files.createDirectory(atPath: precious, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: precious + "/file"))
        try files.createSymbolicLink(atPath: link, withDestinationPath: precious)
        try plist(["Label": id, "ProgramArguments": ["/bin/sleep", "600"], "RunAtLoad": true], agent)
        #expect(ProcessRunner.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", agent]).succeeded)
        #expect(ProcessRunner.run("/bin/launchctl", ["print", "gui/\(getuid())/\(id)"]).succeeded)

        let bundle = try #require(AppInventory.scan(layout).apps.first { $0.path == app })
        let fingerprint = Fingerprint.capture(bundle, homebrew: .scan(layout))
        let items = LeftoverScanner(layout: layout).scan(fingerprint, installed: .scan(layout)).leftovers
        // Refuse to go on if the scan found anything this test did not create.
        try #require(Set(items.map(\.path)) == Set([agent, preference, link] + data))

        let report = Uninstaller(layout: layout).run(fingerprint, leftovers: items.filter(\.isPreselected), resettingPermissions: true)
        #expect(report.failures.isEmpty && report.removed.count == 6)
        #expect(everything.allSatisfy { !exists($0) })
        #expect(exists(precious + "/file"))
        #expect(!ProcessRunner.run("/bin/launchctl", ["print", "gui/\(getuid())/\(id)"]).succeeded)

        let history = RemovalHistory(layout: layout)
        let record = try #require(history.all().first { $0.id == report.recordID })
        #expect(history.restorable(record).count == 6)
        #expect(history.restore(record).isEmpty)
        #expect(everything.allSatisfy { exists($0) })
        #expect(!history.all().contains { $0.id == record.id })
    }
}
