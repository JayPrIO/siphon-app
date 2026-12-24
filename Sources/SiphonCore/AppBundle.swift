import Foundation
import Security

/// An installed app, with the facts needed to tell its files from other apps' files.
public struct AppBundle: Sendable, Hashable, Identifiable, Codable {
    public let path: String
    public let bundleID: String?
    public let name: String
    public let executable: String?
    public let version: String?
    public let teamID: String?
    public let appGroups: [String]
    public var id: String { path }

    public init(path: String, bundleID: String?, name: String, executable: String? = nil,
                version: String? = nil, teamID: String? = nil, appGroups: [String] = []) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.executable = executable
        self.version = version
        self.teamID = teamID
        self.appGroups = appGroups
    }

    public init?(path: String) {
        guard let info = Self.infoDictionary(at: path) else { return nil }
        let signature = Self.signature(at: path)
        self.init(
            path: path,
            bundleID: (info["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            name: String(path.lastComponent.dropLast(4)),
            executable: info["CFBundleExecutable"] as? String,
            version: info["CFBundleShortVersionString"] as? String,
            teamID: signature.teamID,
            appGroups: signature.appGroups
        )
    }

    public var isApple: Bool { bundleID?.lowercased().hasPrefix("com.apple.") ?? false }

    /// All the names this app is known by, for matching folders such as
    /// "Application Support/Rectangle".
    var allNames: Set<String> {
        let info = Self.infoDictionary(at: path)
        let names = [name, executable, info?["CFBundleName"] as? String, info?["CFBundleDisplayName"] as? String]
        return Set(names.compactMap { $0?.lowercased() }.filter { !$0.isEmpty })
    }

    static func infoDictionary(at path: String) -> [String: Any]? {
        for candidate in ["/Contents/Info.plist", "/WrappedBundle/Info.plist"] {
            if let data = FileManager.default.contents(atPath: path + candidate),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               plist["CFBundleIdentifier"] != nil {
                return plist
            }
        }
        return nil
    }

    static func signature(at path: String) -> (teamID: String?, appGroups: [String]) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return (nil, []) }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
              let info = information as? [String: Any] else { return (nil, []) }
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        return (info[kSecCodeInfoTeamIdentifier as String] as? String, groups)
    }
}

public struct AppInventory: Sendable {
    public let apps: [AppBundle]

    public init(apps: [AppBundle]) { self.apps = apps }

    /// Finds apps in the Applications folders, looking inside plain subfolders
    /// but never inside another app.
    public static func scan(_ layout: SystemLayout) -> AppInventory {
        var paths: [String] = []
        func visit(_ folder: String, depth: Int) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                let path = folder + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                if name.hasSuffix(".app") {
                    if info.st_flags & UInt32(SF_RESTRICTED) == 0 { paths.append(path) }
                } else if depth < 3 {
                    visit(path, depth: depth + 1)
                }
            }
        }
        layout.applicationFolders.forEach { visit($0, depth: 0) }
        return AppInventory(apps: paths.compactMap(AppBundle.init(path:)).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        })
    }
}
