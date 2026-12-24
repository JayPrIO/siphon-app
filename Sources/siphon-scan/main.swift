import AppKit
import SiphonCore

// A read-only developer tool: prints what Siphon would find for an app.
// It is not part of the shipped app and has no way to delete anything.
let layout = SystemLayout.current
let inventory = AppInventory.scan(layout)
let homebrew = Homebrew.scan(layout)
let query = CommandLine.arguments.dropFirst().joined(separator: " ").lowercased()

guard !query.isEmpty else {
    for app in inventory.apps {
        let cask = homebrew.cask(for: app).map { "  [brew: \($0.token)\($0.needsAdmin ? ", admin" : "")]" } ?? ""
        print("\(app.name)  \(app.bundleID ?? "no ID")\(cask)")
    }
    exit(0)
}
if query == "--caches" {
    let open = NSWorkspace.shared.runningApplications
    let running = RunningApps(ids: open.compactMap(\.bundleIdentifier), names: open.flatMap {
        [$0.localizedName, $0.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 }
    })
    for item in CacheCleaner(layout: layout).scan(running: running) {
        print("[\(item.isPreselected ? "x" : " ")] \(item.group.rawValue)  \(item.title)  \(item.size / 1024) KB  \(item.isInUse ? "(open) " : "")\(item.paths.count) paths, e.g. \(item.paths[0].replacingOccurrences(of: layout.home, with: "~"))")
    }
    exit(0)
}
guard let app = inventory.apps.first(where: { $0.name.lowercased() == query || $0.bundleID?.lowercased() == query }) else {
    print("No app named “\(query)”.")
    exit(1)
}
let start = Date()
let fingerprint = Fingerprint.capture(app, homebrew: homebrew)
let captured = Date()
let result = LeftoverScanner(layout: layout).scan(fingerprint, installed: inventory)
let finished = Date()
for item in result.leftovers {
    let flags = [item.isPreselected ? "x" : " "].joined()
    let notes = [item.isShared ? "shared" : nil, item.mayHoldDocuments ? "documents?" : nil, item.needsAdmin ? "admin" : nil].compactMap { $0 }
    let path = item.path.replacingOccurrences(of: layout.home, with: "~")
    print("[\(flags)] \(item.confidence)  \(path)  \(notes.isEmpty ? "" : "(\(notes.joined(separator: ", "))) ")— \(item.evidence.map(\.reason).joined(separator: "; "))")
}
print("\(result.leftovers.count) items, \(result.leftovers.filter(\.isPreselected).count) preselected, \(result.unreadable.count) unreadable folders")
print(String(format: "snapshot %.2fs, scan %.2fs", captured.timeIntervalSince(start), finished.timeIntervalSince(captured)))
