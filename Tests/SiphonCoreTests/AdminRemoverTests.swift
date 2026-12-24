import Foundation
import Testing
@testable import SiphonCore

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String]] = []
    func add(_ call: [String]) { lock.withLock { stored.append(call) } }
    var all: [[String]] { lock.withLock { stored } }
}

@Suite struct AdminRemoverTests {
    let mac: FakeMac
    let app: AppBundle
    let jobPath: String
    private let calls = Calls()
    init() throws {
        mac = try FakeMac()
        app = try #require(AppBundle(path: mac.app("Example", id: "com.acme.example")))
        jobPath = try mac.plist(mac.layout.system("/Library/LaunchDaemons/com.acme.example.plist"), ["Label": "com.acme.example"])
    }

    func leftovers() -> [Leftover] {
        LeftoverScanner(layout: mac.layout).scan(Fingerprint(app: app), installed: .scan(mac.layout)).leftovers
    }

    /// Stands in for osascript. `deletes` mimics the user approving in Finder.
    private func remover(deletes: Bool) -> AdminRemover {
        AdminRemover(layout: mac.layout) { [calls] arguments in
            calls.add(arguments)
            if deletes, let start = arguments.firstIndex(of: "--") {
                for path in arguments[(start + 1)...] { try? FileManager.default.removeItem(atPath: path) }
            }
            return .init(status: deletes ? 0 : 1, stdout: "", stderr: deletes ? "" : "execution error: User canceled. (-128)")
        }
    }

    @Test func movesFilesWithFinderAndStopsTheService() throws {
        let report = remover(deletes: true).remove(app: app, leftovers: leftovers(), receipts: ["com.acme.pkg", "com.apple.pkg.Core", "x; id"])
        #expect(Set(report.removed) == [app.path, jobPath] && report.failures.isEmpty)
        #expect(calls.all.count == 2)
        #expect(calls.all[1][1] == "do shell script \"/bin/launchctl bootout system/com.acme.example; /usr/sbin/pkgutil --forget com.acme.pkg; true\" with administrator privileges")
    }

    @Test func cancellingChangesNothingElse() {
        let report = remover(deletes: false).remove(app: app, leftovers: leftovers(), receipts: ["com.acme.pkg"])
        #expect(report.removed.isEmpty && calls.all.count == 1)
        #expect(report.failures.first?.reason == "The password request was cancelled.")
    }

    @Test func neverBuildsCommandsFromOddNames() {
        for text in ["a b", "$(id)", "-x", "a;b", "a\"b", "a\nb", "a\n", "`id`", "a'b", "", "a/b"] {
            #expect(AdminRemover.rootCommand(jobLabels: [text], receipts: [text], links: ["/usr/local/bin/" + text]) == nil, "\(text)")
        }
        for link in ["/etc/passwd", "/usr/local/bin/../x", "/usr/local/bin/a/b", "/usr/local/bin", "usr/local/bin/x"] {
            #expect(AdminRemover.rootCommand(jobLabels: [], receipts: [], links: [link]) == nil, "\(link)")
        }
        #expect(AdminRemover.rootCommand(jobLabels: [], receipts: [], links: ["/usr/local/bin/code"]) == "/bin/rm -f /usr/local/bin/code; true")
    }

    @Test func finderScriptCompiles() throws {
        let source = mac.base + "/finder.applescript"
        try AdminRemover.finderScript.write(toFile: source, atomically: true, encoding: .utf8)
        #expect(ProcessRunner.run("/usr/bin/osacompile", ["-o", mac.base + "/finder.scpt", source]).succeeded)
    }
}
