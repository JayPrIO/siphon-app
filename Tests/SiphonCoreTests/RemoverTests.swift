import Foundation
import Testing
@testable import SiphonCore

struct FakeTrash: TrashCan {
    let folder: String
    var failing: String? = nil
    func moveToTrash(_ path: String) throws -> String {
        if let failing, path.hasSuffix(failing) { throw CocoaError(.fileWriteNoPermission) }
        let destination = folder + "/" + UUID().uuidString + "-" + (path as NSString).lastPathComponent
        try FileManager.default.moveItem(atPath: path, toPath: destination)
        return destination
    }
}

@Suite struct RemoverTests {
    let mac: FakeMac
    let appPath: String
    let app: AppBundle
    init() throws {
        mac = try FakeMac()
        appPath = try mac.app("Example", id: "com.acme.example")
        app = try #require(AppBundle(path: appPath))
        try mac.file(mac.layout.library("Preferences/com.acme.example.plist"), "settings")
        try mac.folder(mac.layout.library("Application Support/Acme/Example"))
        try mac.folder(mac.layout.library("Caches/com.acme.example"))
    }

    func leftovers() -> [Leftover] {
        LeftoverScanner(layout: mac.layout).scan(Fingerprint(app: app), installed: .scan(mac.layout)).leftovers
    }

    @Test func removesEverythingThenRestoresIt() throws {
        let items = leftovers()
        #expect(items.count == 3)
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: app, leftovers: items, name: "Example")
        #expect(report.failures.isEmpty && report.needsAdmin.isEmpty)
        #expect(report.removed.count == 4)
        #expect(!mac.exists(appPath))
        #expect(items.allSatisfy { !mac.exists($0.path) })
        #expect(!mac.exists(mac.layout.library("Application Support/Acme"))) // emptied developer folder
        #expect(mac.exists(mac.layout.library("Application Support")))
        #expect(leftovers().isEmpty)

        let history = RemovalHistory(layout: mac.layout)
        let record = try #require(history.all().first)
        #expect(record.id == report.recordID && history.restorable(record).count == 4)
        #expect(history.restore(record).isEmpty)
        #expect(mac.exists(appPath + "/Contents/MacOS/Example"))
        #expect(items.allSatisfy { mac.exists($0.path) })
        #expect(try String(contentsOfFile: mac.layout.library("Preferences/com.acme.example.plist"), encoding: .utf8) == "settings")
        #expect(history.all().isEmpty)
    }

    @Test func leavesDataAloneWhenTheAppCannotBeRemoved() throws {
        let items = leftovers()
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash, failing: "Example.app"))
            .remove(app: app, leftovers: items, name: "Example")
        #expect(report.failures.count == 1 && report.removed.isEmpty)
        #expect(items.allSatisfy { mac.exists($0.path) })
    }

    @Test func leavesDataAloneUntilAnAdministratorRemovesTheApp() throws {
        let items = leftovers()
        chmod(appPath, 0o555)
        defer { chmod(appPath, 0o755) }
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: app, leftovers: items, name: "Example")
        #expect(report.needsAdmin == [appPath] && report.removed.isEmpty)
        #expect(items.allSatisfy { mac.exists($0.path) })
    }

    @Test func skipsItemsReplacedSinceTheScan() throws {
        let items = leftovers()
        let path = mac.layout.library("Preferences/com.acme.example.plist")
        try FileManager.default.moveItem(atPath: path, toPath: mac.base + "/old")
        try mac.file(path, "replacement")
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: nil, leftovers: items, name: "Example")
        #expect(report.failures.map(\.path) == [path])
        #expect(mac.exists(path))
    }

    @Test func refusesFoldersSwappedForSymlinks() throws {
        let items = leftovers()
        let folder = mac.layout.library("Application Support/Acme")
        try mac.folder(mac.home + "/Documents/Example")
        try FileManager.default.moveItem(atPath: folder, toPath: mac.base + "/moved")
        try FileManager.default.createSymbolicLink(atPath: folder, withDestinationPath: mac.home + "/Documents")
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: nil, leftovers: items, name: "Example")
        #expect(report.failures.map(\.path) == [folder + "/Example"])
        #expect(mac.exists(mac.home + "/Documents/Example/content.txt"))
    }

    @Test func setsAsideItemsThatNeedAnAdministrator() throws {
        let locked = mac.layout.system("/Library/LaunchDaemons")
        let job = try mac.file(locked + "/com.acme.example.plist")
        chmod(locked, 0o555)
        defer { chmod(locked, 0o755) }
        let report = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: nil, leftovers: leftovers(), name: "Example")
        #expect(report.needsAdmin == [job] && mac.exists(job))
        #expect(report.removed.count == 3)
    }

    @Test func restoreNeverOverwritesAndKeepsTheRecord() throws {
        _ = Remover(layout: mac.layout, trash: FakeTrash(folder: mac.trash)).remove(app: app, leftovers: leftovers(), name: "Example")
        let path = try mac.file(mac.layout.library("Preferences/com.acme.example.plist"), "new")
        let history = RemovalHistory(layout: mac.layout)
        let failures = history.restore(try #require(history.all().first))
        #expect(failures.map(\.path) == [path])
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "new")
        #expect(history.all().first?.items.count == 1)
    }

    @Test func restoreRefusesTamperedRecords() throws {
        let source = try mac.file(mac.trash + "/payload")
        let history = RemovalHistory(layout: mac.layout)
        for target in [mac.home + "/Documents/x", mac.home + "/.zshrc", mac.layout.library("LaunchAgents/com.apple.evil.plist"),
                       mac.layout.library("Preferences/../../x")] {
            let item = RemovalRecord.Item(original: target, trashed: source, size: 1, identity: FileIdentity(path: source))
            #expect(history.restore(RemovalRecord(name: "x", items: [item])).count == 1, "\(target)")
        }
        #expect(mac.exists(source))
    }
}
