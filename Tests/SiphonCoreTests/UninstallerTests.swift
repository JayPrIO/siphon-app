import Foundation
import Testing
@testable import SiphonCore

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func add(_ entry: String) { lock.withLock { stored.append(entry) } }
    var entries: [String] { lock.withLock { stored } }
}

@Suite struct UninstallerTests {
    let mac: FakeMac
    let app: AppBundle
    let agent: String
    private let log = Log()
    init() throws {
        mac = try FakeMac()
        app = try #require(AppBundle(path: mac.app("Example", id: "com.acme.example")))
        agent = try mac.plist(mac.layout.library("LaunchAgents/com.acme.example.plist"), ["Label": "com.acme.example"])
        try mac.folder(mac.layout.library("Caches/com.acme.example"))
    }

    private func uninstaller(approves: Bool = true) -> Uninstaller {
        let mac = mac, log = log
        return Uninstaller(
            remover: Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)),
            admin: AdminRemover(layout: mac.layout) { arguments in
                log.add("admin")
                if approves, let start = arguments.firstIndex(of: "--") {
                    for path in arguments[(start + 1)...] { chmod(path, 0o755); try? FileManager.default.removeItem(atPath: path) }
                }
                return .init(status: approves ? 0 : 1, stdout: "", stderr: approves ? "" : "(-128)")
            },
            stopJob: { log.add("stop " + ($0 as NSString).lastPathComponent + (mac.exists($0) ? "" : " too late")) },
            resetPermissions: { log.add("reset " + $0) }
        )
    }

    func scan() -> (Fingerprint, [Leftover]) {
        let fingerprint = Fingerprint(app: app)
        return (fingerprint, LeftoverScanner(layout: mac.layout).scan(fingerprint, installed: .scan(mac.layout)).leftovers)
    }

    @Test func removesAppThenDataInOneRecord() throws {
        let (fingerprint, items) = scan()
        let report = uninstaller().run(fingerprint, leftovers: items, resettingPermissions: true)
        #expect(report.failures.isEmpty && report.removed.count == 3)
        #expect(log.entries == ["reset com.acme.example", "stop com.acme.example.plist"])
        let records = RemovalHistory(layout: mac.layout).all()
        #expect(records.count == 1 && records[0].items.count == 3 && records[0].id == report.recordID)
        #expect(RemovalHistory(layout: mac.layout).restore(records[0]).isEmpty)
        #expect(mac.exists(app.path) && mac.exists(agent))
    }

    @Test func cancellingThePasswordKeepsAppAndData() {
        chmod(app.path, 0o555)
        defer { chmod(app.path, 0o755) }
        let (fingerprint, items) = scan()
        let report = uninstaller(approves: false).run(fingerprint, leftovers: items, resettingPermissions: false)
        #expect(report.removed.isEmpty && report.failures.count == 1)
        #expect(mac.exists(app.path) && items.allSatisfy { mac.exists($0.path) })
        #expect(log.entries == ["admin"]) // nothing was stopped either
    }

    @Test func removesRootOwnedAppsThroughFinder() throws {
        chmod(app.path, 0o555)
        let (fingerprint, items) = scan()
        let report = uninstaller().run(fingerprint, leftovers: items, resettingPermissions: false)
        #expect(report.failures.isEmpty && report.removed.count == 3 && !mac.exists(app.path))
        #expect(log.entries == ["admin", "stop com.acme.example.plist"])
        let record = try #require(RemovalHistory(layout: mac.layout).all().first)
        #expect(record.viaFinder == [app.path] && record.items.count == 2)
    }

    @Test func cleansUpAfterTheAppIsAlreadyGone() throws {
        let (fingerprint, items) = scan()
        try FileManager.default.removeItem(atPath: app.path) // what brew does
        let report = uninstaller().run(fingerprint, leftovers: items, resettingPermissions: true)
        #expect(report.failures.isEmpty && report.removed.count == 2)
        #expect(!log.entries.contains { $0.hasPrefix("reset") })
    }
}
