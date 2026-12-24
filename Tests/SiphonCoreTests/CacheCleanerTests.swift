import Foundation
import Testing
@testable import SiphonCore

@Suite struct CacheCleanerTests {
    let mac: FakeMac
    let cleaner: CacheCleaner
    let idle = RunningApps(ids: [String](), names: [String]())
    init() throws {
        mac = try FakeMac()
        cleaner = CacheCleaner(layout: mac.layout)
    }

    func age(_ path: String, days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86400)], ofItemAtPath: path)
    }

    @Test func clearsKnownCachesAndKeepsEverythingElse() throws {
        let caches = mac.layout.library("Caches"), support = mac.layout.library("Application Support")
        let old = try mac.file(mac.layout.library("Logs/Example/old.log")); try age(old, days: 30)
        let crash = try mac.file(mac.layout.library("Logs/DiagnosticReports/Example-2026-01-01-120000.ips")); try age(crash, days: 30)
        let clear = [
            crash,
            try mac.file(caches + "/com.acme.app/Cache.db"), try mac.folder(caches + "/com.acme.app/fsCachedData"),
            try mac.folder(caches + "/com.acme.app.ShipIt"), try mac.folder(caches + "/Google/Chrome/Default/Code Cache"),
            try mac.folder(caches + "/Firefox/Profiles/abc.default/cache2"), try mac.folder(support + "/Electron App/GPUCache"), old,
        ]
        try mac.file(support + "/Electron App/Preferences"); try mac.folder(support + "/Electron App/Local Storage")
        let recent = try mac.file(mac.layout.library("Logs/Example/new.log"))
        let oldDocument = try mac.file(mac.layout.library("Logs/Example/notes.txt")); try age(oldDocument, days: 30)
        let keep = [
            try mac.folder(caches + "/com.acme.app/OfflineMaps"), try mac.folder(caches + "/JetBrains/IDEA/LocalHistory"),
            try mac.file(caches + "/com.apple.Safari/Cache.db"), try mac.file(caches + "/familycircled/Cache.db"), try mac.folder(support + "/Electron App/IndexedDB"),
            try mac.folder(support + "/Electron App/Service Worker/CacheStorage"),
            try mac.folder(support + "/Not Chromium/Cache"), recent, oldDocument,
        ]
        let items = cleaner.scan(running: idle)
        #expect(Set(items.flatMap(\.paths)) == Set(clear))
        let result = cleaner.clear(items, running: idle)
        #expect(result.failures.isEmpty && result.freed > 0)
        #expect(clear.allSatisfy { !mac.exists($0) })
        #expect(keep.allSatisfy { mac.exists($0) })
    }

    @Test func leavesOpenAppsAlone() throws {
        let path = try mac.file(mac.layout.library("Caches/com.acme.app/Cache.db"))
        let running = RunningApps(ids: ["com.acme.App"], names: [String]())
        let item = try #require(cleaner.scan(running: running).first)
        #expect(item.isInUse && !item.isPreselected)
        // It was closed during the scan but opened before clearing.
        let result = cleaner.clear(cleaner.scan(running: idle), running: running)
        #expect(result.failures.count == 1 && mac.exists(path))
    }

    /// The process may have a different name from the folder, so the lock decides.
    @Test func leavesOpenChromiumProfilesAlone() throws {
        let root = mac.layout.library("Application Support/Odd Name")
        let cache = try mac.folder(root + "/Default/GPUCache")
        try mac.file(root + "/Default/Preferences"); try mac.folder(root + "/Default/Local Storage")
        let items = cleaner.scan(running: idle)
        #expect(items.count == 1 && !items[0].isInUse)
        try FileManager.default.createSymbolicLink(atPath: root + "/SingletonLock", withDestinationPath: "host-123")
        #expect(cleaner.scan(running: idle)[0].isInUse)
        #expect(cleaner.clear(items, running: idle).failures.count == 1 && mac.exists(cache))
    }

    @Test func noticesOpenDatabases() throws {
        let path = try mac.file(mac.layout.library("Caches/com.acme.app/Cache.db"))
        #expect(!CacheCleaner.isOpen(path))
        let handle = try #require(FileHandle(forReadingAtPath: path))
        #expect(CacheCleaner.isOpen(path))
        try handle.close()
    }

    @Test func developerCachesAreOptIn() throws {
        try mac.folder(mac.home + "/.npm/_cacache")
        let item = try #require(cleaner.scan(running: idle).first)
        #expect(item.group == .developer && !item.isPreselected)
    }

    @Test func neverFollowsSymlinks() throws {
        let documents = try mac.folder(mac.home + "/Documents")
        let app = mac.layout.library("Caches/com.acme.app")
        try mac.file(app + "/keep")
        try FileManager.default.createSymbolicLink(atPath: app + "/fsCachedData", withDestinationPath: documents)
        try FileManager.default.createSymbolicLink(atPath: mac.layout.library("Caches/com.evil.app"), withDestinationPath: documents)
        try mac.folder(documents + "/fsCachedData")
        #expect(cleaner.scan(running: idle).isEmpty)
        let forged = CacheItem(id: "x", title: "x", detail: "", group: .apps, paths: [
            documents, app + "/fsCachedData", mac.layout.library("Caches/com.evil.app/fsCachedData"),
            app + "/../../../Documents", mac.layout.library("Caches"), mac.home,
        ], size: 1, isInUse: false)
        #expect(cleaner.clear([forged], running: idle).failures.count == 6)
        #expect(mac.exists(documents + "/content.txt") && mac.exists(documents + "/fsCachedData/content.txt"))
    }
}
