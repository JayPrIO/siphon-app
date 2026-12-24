import AppKit
import Observation
import SiphonCore

@MainActor @Observable
final class CleanupModel {
    let layout: SystemLayout
    var items: [CacheItem] = []
    var selected: Set<String> = []
    var isScanning = false
    var isClearing = false
    var hasScanned = false
    var result: (freed: Int64, failures: [RemovalReport.Failure])?

    init(layout: SystemLayout) { self.layout = layout }

    var selectedItems: [CacheItem] { items.filter { selected.contains($0.id) } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        let layout = layout, running = AppModel.runningApps()
        items = await Task.detached { CacheCleaner(layout: layout).scan(running: running) }.value
        selected = Set(items.filter(\.isPreselected).map(\.id))
        isScanning = false
        hasScanned = true
    }

    func clear() async {
        isClearing = true
        let layout = layout, items = selectedItems, running = AppModel.runningApps()
        result = await Task.detached { CacheCleaner(layout: layout).clear(items, running: running) }.value
        isClearing = false
        await scan()
    }
}
