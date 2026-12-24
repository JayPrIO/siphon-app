import Foundation
import Testing
@testable import SiphonCore

@Suite struct UnfinishedStoreTests {
    let mac: FakeMac
    init() throws { mac = try FakeMac() }

    @Test func findsLeftoversLongAfterTheAppIsGone() throws {
        let path = try mac.app("Example", id: "com.acme.example")
        let file = try mac.file(mac.layout.library("Preferences/com.acme.example.plist"))
        let app = try #require(AppBundle(path: path))
        let store = UnfinishedStore(layout: mac.layout)
        store.save(Fingerprint(app: app, receipts: [.init(id: "com.acme.pkg", paths: ["/a"])], cask: Cask(token: "example", prefix: "/opt/homebrew")))
        #expect(store.all().isEmpty) // still installed, so its files are in use
        try FileManager.default.removeItem(atPath: path)

        let entry = try #require(UnfinishedStore(layout: mac.layout).all().first)
        #expect(entry.cask?.token == "example" && entry.receipts.count == 1)
        let found = LeftoverScanner(layout: mac.layout).scan(entry, installed: .scan(mac.layout)).leftovers
        #expect(found.map(\.path) == [file] && found[0].isPreselected)
        store.remove(app)
        #expect(store.all().isEmpty)
        #expect(!mac.exists(mac.layout.siphonSupport + "/Unfinished.json"))
    }

    @Test func findsHomebrewDownloads() throws {
        let app = try #require(AppBundle(path: mac.app("Example", id: "com.acme.example")))
        let cache = mac.layout.library("Caches/Homebrew")
        let download = try mac.file(cache + "/downloads/abc--example.zip")
        try mac.file(cache + "/downloads/def--other.zip")
        try mac.file(cache + "/Cask/example-pro--1.0.zip")
        let link = cache + "/Cask/example--1.0.zip"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: download)
        // A link that leads outside brew's own folder must not drag its target along.
        try FileManager.default.createSymbolicLink(atPath: cache + "/Cask/example--2.0.zip", withDestinationPath: mac.file(mac.home + "/Documents/mine.zip"))
        let print = Fingerprint(app: app, cask: Cask(token: "example", prefix: "/opt/homebrew"))
        let found = LeftoverScanner(layout: mac.layout).scan(print, installed: .scan(mac.layout)).leftovers
        #expect(Set(found.map(\.path)) == [link, cache + "/Cask/example--2.0.zip", download])
    }
}
