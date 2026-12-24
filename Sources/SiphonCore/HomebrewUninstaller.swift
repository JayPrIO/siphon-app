import Foundation

/// Uninstalls a cask through Homebrew itself, so brew's own records stay right.
public struct HomebrewUninstaller: Sendable {
    public init() {}

    static func arguments(for cask: Cask) -> [String] { ["uninstall", "--cask", cask.token] }

    /// A small, predictable environment. Brew must not update itself or remove
    /// other packages as a side effect of uninstalling one app.
    static func environment(for cask: Cask) -> [String: String] {
        var environment = [
            "PATH": "\(cask.prefix)/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LANG": "en_US.UTF-8",
        ]
        environment.merge(settings) { $1 }
        // Fail at once instead of waiting for a password nobody can type.
        environment["SUDO_ASKPASS"] = "/usr/bin/false"
        return environment
    }

    private static let settings = [
        "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_AUTOREMOVE": "1",
        "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1",
    ]

    /// Runs brew in the background. Only for casks that need no password.
    /// Returns nil on success, or an explanation.
    public func run(_ cask: Cask) -> String? {
        guard Homebrew.isValid(token: cask.token) else { return "The cask name is not valid." }
        let output = ProcessRunner.run("\(cask.prefix)/bin/brew", Self.arguments(for: cask),
                                       environment: Self.environment(for: cask), timeout: 300)
        if !Homebrew.isInstalled(cask) { return nil }
        let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "Homebrew did not remove \(cask.token)." : message
    }

    /// Writes a script for Terminal, where the user can type a password to
    /// brew directly. Siphon never sees it.
    public func terminalScript(for cask: Cask) throws -> URL {
        guard Homebrew.isValid(token: cask.token) else { throw CocoaError(.fileWriteInvalidFileName) }
        let exports = Self.settings.sorted { $0.key < $1.key }.map { "export \($0.key)=\($0.value)" }.joined(separator: "\n")
        let script = """
        #!/bin/bash
        # Written by Siphon. Uninstalls one Homebrew cask, then deletes itself.
        rm -f -- "$0"
        rmdir -- "$(dirname -- "$0")"
        cd ~
        clear
        \(exports)
        echo "Siphon is asking Homebrew to uninstall \(cask.token)."
        echo
        '\(cask.prefix)/bin/brew' \(Self.arguments(for: cask).joined(separator: " "))
        echo
        echo "Done. Return to Siphon to look for leftovers."
        """
        let folder = FileManager.default.temporaryDirectory.appending(path: "siphon-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: "Uninstall \(cask.token).command")
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file
    }
}
