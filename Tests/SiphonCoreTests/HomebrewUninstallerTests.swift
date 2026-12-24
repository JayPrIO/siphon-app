import Foundation
import Testing
@testable import SiphonCore

@Suite struct HomebrewUninstallerTests {
    let mac: FakeMac
    let prefix: String
    init() throws {
        mac = try FakeMac()
        prefix = mac.layout.system("/opt/homebrew")
        try mac.file(prefix + "/Caskroom/example/.metadata/INSTALL_RECEIPT.json", "{}")
    }

    func fakeBrew(_ body: String) throws {
        let brew = try mac.file(prefix + "/bin/brew", "#!/bin/bash\n" + body)
        chmod(brew, 0o755)
    }

    @Test func runsBrewWithoutSideEffects() throws {
        try fakeBrew(#"echo "$@|$HOMEBREW_NO_AUTO_UPDATE|$HOMEBREW_NO_AUTOREMOVE" > "\#(mac.base)/args"; rm -r "\#(prefix)/Caskroom/example""#)
        let cask = Cask(token: "example", prefix: prefix)
        #expect(Homebrew.isInstalled(cask))
        #expect(HomebrewUninstaller().run(cask) == nil)
        #expect(!Homebrew.isInstalled(cask))
        #expect(try String(contentsOfFile: mac.base + "/args", encoding: .utf8) == "uninstall --cask example|1|1\n")
    }

    /// Success is judged by the result on disk, not by brew's exit code.
    @Test func reportsFailureWhenTheCaskIsStillThere() throws {
        try fakeBrew("echo 'Error: no' >&2; exit 0")
        #expect(HomebrewUninstaller().run(Cask(token: "example", prefix: prefix)) == "Error: no")
    }

    @Test(arguments: ["a; rm -rf ~", "$(id)", "--force", "", "a b", "A'", "../x", "abc\n"])
    func refusesOddTokens(token: String) {
        let cask = Cask(token: token, prefix: prefix)
        #expect(HomebrewUninstaller().run(cask) != nil)
        #expect(throws: (any Error).self) { try HomebrewUninstaller().terminalScript(for: cask) }
    }

    @Test func terminalScriptIsPrivateValidAndNeverZaps() throws {
        let file = try HomebrewUninstaller().terminalScript(for: Cask(token: "logi-options+", prefix: "/opt/homebrew"))
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("'/opt/homebrew/bin/brew' uninstall --cask logi-options+"))
        #expect(!text.contains("--zap"))
        #expect(ProcessRunner.run("/bin/bash", ["-n", file.path]).succeeded)
        #expect(text.contains("rmdir"))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }
}

extension HomebrewUninstallerTests {
    @Test func terminalScriptRunsBrewAndLeavesNothingBehind() throws {
        try fakeBrew(#"echo "$@" > "\#(mac.base)/args""#)
        let file = try HomebrewUninstaller().terminalScript(for: Cask(token: "example", prefix: prefix))
        #expect(ProcessRunner.run(file.path, [], environment: ["PATH": "/usr/bin:/bin", "HOME": mac.home, "TERM": "xterm"]).succeeded)
        #expect(try String(contentsOfFile: mac.base + "/args", encoding: .utf8) == "uninstall --cask example\n")
        #expect(!mac.exists(file.path) && !mac.exists(file.deletingLastPathComponent().path))
    }
}
