import Foundation
import Testing
@testable import SiphonCore

@Suite struct ScannerTests {
    let mac: FakeMac
    init() throws { mac = try FakeMac() }

    func scan(_ appPath: String, receipts: [PackageReceipt] = [], cask: Cask? = nil) throws -> [String: Leftover] {
        let app = try #require(AppBundle(path: appPath))
        let result = LeftoverScanner(layout: mac.layout)
            .scan(Fingerprint(app: app, receipts: receipts, cask: cask), installed: .scan(mac.layout))
        return Dictionary(uniqueKeysWithValues: result.leftovers.map { ($0.path, $0) })
    }

    @Test func findsFilesNamedAfterTheAppID() throws {
        let app = try mac.app("Example", id: "com.acme.Example")
        let expected = [
            try mac.folder(mac.layout.library("Caches/com.acme.Example")),
            try mac.folder(mac.layout.library("Caches/com.acme.Example.ShipIt")),
            try mac.file(mac.layout.library("Preferences/com.acme.example.plist")),
            try mac.file(mac.layout.library("Preferences/ByHost/com.acme.Example.ABCDEF01-2345-6789-ABCD-EF0123456789.plist")),
            try mac.folder(mac.layout.library("Saved Application State/com.acme.Example.savedState")),
            try mac.file(mac.layout.library("HTTPStorages/com.acme.Example.binarycookies")),
            try mac.file(mac.layout.library(ScanLocation.recentDocuments + "/com.acme.example.sfl4")),
            try mac.folder(mac.layout.darwinUserDirectories[0] + "/com.acme.Example"),
        ]
        let found = try scan(app)
        #expect(Set(found.keys) == Set(expected))
        #expect(found.values.allSatisfy { $0.isPreselected })
        #expect(found.values.allSatisfy { !$0.evidence.isEmpty })
    }

    /// The real false positive seen while researching: "logi" also matches Logic and loginwindow.
    @Test func doesNotConfuseSimilarNames() throws {
        let app = try mac.app("Logi", id: "com.logi.optionsplus")
        try mac.folder(mac.layout.library("Application Support/Logic"))
        try mac.file(mac.layout.library("Preferences/com.apple.loginwindow.plist"))
        try mac.file(mac.layout.library("Preferences/loginwindow.plist"))
        try mac.file(mac.layout.library("Preferences/com.logitude.tool.plist"))
        let mine = try mac.file(mac.layout.library("Preferences/com.logi.optionsplus.driverhost.plist"))
        let scan1 = try scan(app)
        #expect(Set(scan1.keys) == [mine])
    }

    @Test func leavesFilesOfALongerMatchingApp() throws {
        let app = try mac.app("Example", id: "com.acme.example")
        try mac.app("Example Pro", id: "com.acme.example.pro")
        try mac.file(mac.layout.library("Preferences/com.acme.example.pro.plist"))
        try mac.folder(mac.layout.library("Caches/com.acme.example.pro.helper"))
        let mine = try mac.file(mac.layout.library("Preferences/com.acme.example.plist"))
        let scan2 = try scan(app)
        #expect(Set(scan2.keys) == [mine])
    }

    @Test func neverPreselectsWhenAnotherCopyIsInstalled() throws {
        let app = try mac.app("Example", id: "com.acme.example")
        try mac.app("Example Copy", id: "com.acme.example", inside: mac.home + "/Applications")
        let file = try mac.file(mac.layout.library("Preferences/com.acme.example.plist"))
        let scan3 = try scan(app)
        let item = try #require(scan3[file])
        #expect(item.isShared && !item.isPreselected)
    }

    @Test func treatsNamesAsLikelyAndPartialNamesAsPossible() throws {
        let app = try mac.app("Stream Deck", id: "com.elgato.StreamDeck")
        let vendorChild = try mac.folder(mac.layout.library("Application Support/elgato/StreamDeck"))
        let partial = try mac.folder(mac.layout.library("Logs/ElgatoStreamDeck"))
        let found = try scan(app)
        #expect(found[vendorChild]?.confidence == .likely)
        #expect(found[partial]?.confidence == .possible)
        #expect(found.count == 2)
        #expect(found.values.allSatisfy { !$0.isPreselected })
    }

    @Test func flagsDeveloperFilesAsSharedWhenTheyHaveOtherApps() throws {
        let app = try mac.app("One", id: "com.acme.one")
        let file = try mac.file(mac.layout.library("Preferences/com.acme.licence.plist"))
        let scan4 = try scan(app)
        #expect(scan4[file]?.isShared == false)
        try mac.app("Two", id: "com.acme.two")
        let scan5 = try scan(app)
        #expect(scan5[file]?.isShared == true)
    }

    @Test func agreementBetweenHomebrewAndNameIsCertain() throws {
        let app = try mac.app("Rectangle", id: "com.knollsoft.Rectangle")
        let folder = try mac.folder(mac.layout.library("Application Support/Rectangle"))
        let globbed = try mac.file(mac.layout.library("Preferences/net.other.thing.plist"))
        let scan6 = try scan(app)
        #expect(scan6[folder]?.confidence == .likely)
        var cask = Cask(token: "rectangle", prefix: "/opt/homebrew")
        cask.paths = ["~/Library/Application Support/Rectangle", "~/Library/Preferences/net.other.*", "~/Documents", "relative"]
        let found = try scan(app, cask: cask)
        #expect(found[folder]?.isPreselected == true)
        #expect(found[globbed]?.confidence == .likely)
        #expect(found.count == 2)
    }

    @Test func ignoresSharedFoldersListedInReceipts() throws {
        let app = try mac.app("Citrix Workspace", id: "com.citrix.receiver.nomas")
        let folder = try mac.folder(mac.layout.system("/Library/Application Support/Citrix Receiver"))
        let receipt = PackageReceipt(id: "com.citrix.ICAClient", paths: [
            "/Applications", "/Library", "/Library/Application Support", "/Library/Application Support/Citrix Receiver",
            "/Library/Application Support/Citrix Receiver/content.txt", "/Library/LaunchDaemons", "/usr/local/bin",
        ])
        let found = try scan(app, receipts: [receipt])
        #expect(Set(found.keys) == [folder])
        #expect(found[folder]?.confidence == .likely)
    }

    @Test func findsLaunchJobsAndCommandsThatPointIntoTheApp() throws {
        let app = try mac.app("Example", id: "com.acme.example")
        let job = try mac.plist(mac.layout.system("/Library/LaunchDaemons/net.unrelated.name.plist"),
                                ["Label": "net.unrelated.name", "ProgramArguments": [app + "/Contents/MacOS/Example"]])
        try mac.plist(mac.layout.system("/Library/LaunchDaemons/net.other.plist"),
                      ["Label": "net.other", "Program": app + " Pro.app/Contents/MacOS/x"])
        let link = mac.layout.system("/usr/local/bin/example")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: app + "/Contents/MacOS/Example")
        let found = try scan(app)
        #expect(Set(found.keys) == [job, link])
        #expect(found.values.allSatisfy { $0.isPreselected })
    }

    @Test func ignoresSharedComponentsInsideApps() throws {
        let app = try mac.app("Example", id: "com.acme.example")
        let frameworks = app + "/Contents/Frameworks/Sparkle.framework"
        try mac.app("Updater", id: "org.sparkle-project.Sparkle.Updater", inside: frameworks)
        try mac.app("Acme Helper", id: "com.acme.helper", inside: app + "/Contents/Library/LoginItems")
        try mac.folder(mac.layout.library("Caches/org.sparkle-project.Sparkle.Updater"))
        let mine = try mac.folder(mac.layout.library("Caches/com.acme.helper"))
        let scan7 = try scan(app)
        #expect(Set(scan7.keys) == [mine])
    }

    @Test func matchesCrashReportsByExecutable() throws {
        let app = try mac.app("WorkSpaces", id: "com.amazon.workspaces")
        let mine = try mac.file(mac.layout.library("Logs/DiagnosticReports/WorkSpaces-2026-12-24-160627.ips"))
        try mac.file(mac.layout.library("Logs/DiagnosticReports/Other-2026-12-24-160627.ips"))
        let scan8 = try scan(app)
        #expect(scan8[mine]?.isPreselected == true)
        let scan9 = try scan(app)
        #expect(scan9.count == 1)
    }

    @Test func doesNotPreselectContainersWithDocuments() throws {
        let app = try mac.app("Writer", id: "com.acme.writer")
        let container = try mac.folder(mac.layout.library("Containers/com.acme.writer"))
        let scan10 = try scan(app)
        #expect(scan10[container]?.isPreselected == true)
        try mac.file(container + "/Data/Documents/Novel.txt")
        let scan11 = try scan(app)
        let item = try #require(scan11[container])
        #expect(item.mayHoldDocuments && !item.isPreselected)
    }

    @Test func neverReportsAnythingThePolicyRefuses() throws {
        let app = try mac.app("Safari", id: "com.acme.safari")
        try mac.folder(mac.layout.library("Safari"))
        try mac.folder(mac.layout.library("Application Support/Safari"))
        let scan12 = try scan(app)
        #expect(scan12.isEmpty)
    }

    @Test func readsHomebrewRecords() throws {
        let folder = mac.layout.system("/opt/homebrew/Caskroom")
        try mac.file(folder + "/elgato-stream-deck/.metadata/INSTALL_RECEIPT.json", """
        {"uninstall_artifacts":[{"uninstall":[{"launchctl":["com.elgato.StreamDeck*"],"quit":"com.elgato.StreamDeck",
        "delete":["/Applications/Elgato Stream Deck.app"]}]},{"zap":[{"trash":"~/Library/Caches/com.elgato.StreamDeck"}]}]}
        """)
        try mac.file(folder + "/renamed/.metadata/INSTALL_RECEIPT.json",
                     #"{"uninstall_artifacts":[{"app":["Original.app",{"target":"Renamed.app"}]}]}"#)
        try mac.file(folder + "/bad;token/.metadata/INSTALL_RECEIPT.json", "{}")
        let brew = Homebrew.scan(mac.layout)
        #expect(brew.casks.map(\.token) == ["elgato-stream-deck", "renamed"])
        let deck = AppBundle(path: "/Applications/Elgato Stream Deck.app", bundleID: "com.elgato.StreamDeck", name: "Elgato Stream Deck")
        #expect(brew.cask(for: deck)?.needsAdmin == true)
        let renamed = AppBundle(path: "/Applications/Renamed.app", bundleID: "x.y.z", name: "Renamed")
        #expect(brew.cask(for: renamed)?.needsAdmin == false)
        #expect(brew.cask(for: AppBundle(path: "/Applications/No.app", bundleID: "a.b.c", name: "No")) == nil)
    }
}
