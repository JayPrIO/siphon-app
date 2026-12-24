import Foundation
import Testing
@testable import SiphonCore

@Suite struct SafetyPolicyTests {
    let mac: FakeMac
    let policy: SafetyPolicy

    init() throws {
        mac = try FakeMac()
        policy = SafetyPolicy(layout: mac.layout)
    }

    @Test func allowsOrdinaryLeftovers() throws {
        try policy.validateLeftover(mac.folder(mac.layout.library("Application Support/Example")))
        try policy.validateLeftover(mac.file(mac.layout.library("Preferences/com.example.app.plist")))
        try policy.validateLeftover(mac.folder(mac.layout.library("Application Support/Vendor/Example")))
        try policy.validateLeftover(mac.file(mac.layout.system("/Library/LaunchDaemons/com.example.app.plist")))
        try policy.validateLeftover(mac.folder(mac.layout.system("/Library/Example")))
    }

    @Test func refusesEveryScanLocationAndItsParents() {
        for location in policy.locations {
            var path = location.path
            while path.count > mac.base.count {
                #expect(throws: SafetyPolicy.Violation.self, "\(path)") { try policy.validateLeftover(path) }
                path = path.parentPath
            }
        }
    }

    @Test(arguments: ["com.apple.finder.plist", "loginwindow.plist", ".GlobalPreferences.plist", "COM.APPLE.dock.plist"])
    func refusesAppleFiles(name: String) throws {
        let path = try mac.file(mac.layout.library("Preferences/" + name))
        #expect(throws: SafetyPolicy.Violation.protectedName(name)) { try policy.validateLeftover(path) }
    }

    @Test func refusesAppleGroupContainers() throws {
        for name in ["group.com.apple.notes", "243LU875E5.groups.com.apple.podcasts"] {
            let path = try mac.folder(mac.layout.library("Group Containers/" + name))
            #expect(throws: SafetyPolicy.Violation.protectedName(name)) { try policy.validateLeftover(path) }
        }
    }

    @Test func allowsRecentDocumentListsInsideAppleFolder() throws {
        try policy.validateLeftover(mac.file(mac.layout.library(ScanLocation.recentDocuments + "/com.example.app.sfl4")))
    }

    @Test func refusesUserFilesAndStockFolders() throws {
        for path in [
            try mac.folder(mac.home + "/Documents"), try mac.file(mac.home + "/Documents/report.txt"),
            try mac.folder(mac.home + "/.ssh"), try mac.file(mac.home + "/.zshrc"),
            try mac.folder(mac.layout.library("Keychains")), try mac.folder(mac.layout.library("Mobile Documents")),
            try mac.folder(mac.layout.system("/Library/Fonts")), try mac.folder(mac.layout.system("/opt/homebrew")),
            try mac.file(mac.layout.system("/usr/local/bin/tool")), try mac.folder(mac.layout.system("/System/Library")),
        ] {
            #expect(throws: SafetyPolicy.Violation.self, "\(path)") { try policy.validateLeftover(path) }
        }
    }

    @Test func refusesMalformedPaths() throws {
        let support = mac.layout.library("Application Support")
        try mac.folder(support + "/Example")
        for path in ["", "/", "relative", support + "/../Preferences", support + "//Example", support + "/Example/",
                     support + "/./Example", support + "/Exam\nple"] {
            #expect(throws: SafetyPolicy.Violation.malformedPath, "\(path)") { try policy.validateLeftover(path) }
        }
        #expect(throws: SafetyPolicy.Violation.missing) { try policy.validateLeftover(support + "/Nope") }
    }

    @Test func refusesPathsThroughSymlinks() throws {
        try mac.folder(mac.home + "/Documents/Private")
        let link = mac.layout.library("Application Support/Link")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: mac.home + "/Documents")
        #expect(throws: SafetyPolicy.Violation.throughSymlink) { try policy.validateLeftover(link + "/Private") }
        try policy.validateLeftover(link) // the link itself is fine: only the link would be moved
    }

    @Test func refusesPathsTooDeep() throws {
        let path = try mac.folder(mac.layout.library("Application Support/a/b/c/d"))
        #expect(throws: SafetyPolicy.Violation.outsideAllowedFolders) { try policy.validateLeftover(path) }
    }

    @Test func checksApps() throws {
        try policy.validateApp(mac.app("Example", id: "com.example.app"))
        let nested = try mac.app("Helper", id: "com.example.helper", inside: mac.layout.system("/Applications/Example.app/Contents"))
        #expect(throws: SafetyPolicy.Violation.notAnApp) { try policy.validateApp(nested) }
        let elsewhere = try mac.app("Example", id: "com.example.app", inside: mac.home + "/Documents")
        #expect(throws: SafetyPolicy.Violation.notAnApp) { try policy.validateApp(elsewhere) }
        let siphon = try mac.app("Siphon", id: SystemLayout.siphonBundleID)
        #expect(throws: SafetyPolicy.Violation.siphonItself) { try policy.validateApp(siphon) }
    }

    @Test func inventoryFindsNestedFoldersButNotNestedApps() throws {
        try mac.app("One", id: "com.example.one")
        try mac.app("Two", id: "com.example.two", inside: mac.layout.system("/Applications/Utilities"))
        try mac.app("Inner", id: "com.example.inner", inside: mac.layout.system("/Applications/One.app/Contents"))
        #expect(AppInventory.scan(mac.layout).apps.map(\.name) == ["One", "Two"])
    }
}
