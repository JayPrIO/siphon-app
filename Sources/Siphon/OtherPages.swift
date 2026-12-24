import SiphonCore
import SwiftUI

struct CleanupPage: View {
    @Bindable var cleanup: CleanupModel
    @Environment(AppModel.self) private var model
    @State private var confirms = false

    var body: some View {
        VStack(spacing: 0) {
            if cleanup.isScanning && cleanup.items.isEmpty || cleanup.isClearing {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(cleanup.isClearing ? "Clearing…" : "Looking for caches…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
                Divider()
                footer.padding(16)
            }
        }
        .navigationTitle("Clean Up")
        .task { if !cleanup.hasScanned { await cleanup.scan() } }
        .confirmationDialog("Clear \(cleanup.selectedSize.formattedSize)?", isPresented: $confirms) {
            Button("Clear", role: .destructive) { Task { await cleanup.clear() } }
        } message: { Text("This deletes the selected caches for good. Apps make them again when needed.") }
    }

    private var list: some View {
        List {
            ForEach(CacheItem.Group.allCases, id: \.self) { group in
                let items = cleanup.items.filter { $0.group == group }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { row($0) }
                    } header: { Text(group.rawValue) } footer: {
                        if group == .developer {
                            Text("Not selected for you. These are safe to clear, but slow to rebuild.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overlay {
            if cleanup.items.isEmpty {
                ContentUnavailableView("Nothing to clear", systemImage: "checkmark.circle",
                                       description: Text("Siphon only lists caches it knows are safe to remove."))
            }
        }
    }

    private func row(_ item: CacheItem) -> some View {
        Toggle(isOn: Binding { cleanup.selected.contains(item.id) } set: {
            if $0 { cleanup.selected.insert(item.id) } else { cleanup.selected.remove(item.id) }
        }) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.appName(for: item.title))
                    Text(item.isInUse ? "Open now. Quit it to clear its cache." : item.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.size.formattedSize).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .toggleStyle(.checkbox).disabled(item.isInUse)
        .help(item.paths.prefix(8).map { model.display($0) }.joined(separator: "\n"))
    }

    private var footer: some View {
        HStack {
            if let result = cleanup.result {
                Label("Freed \(result.freed.formattedSize)" + (result.failures.isEmpty ? "" : ", skipped \(result.failures.count)"),
                      systemImage: "checkmark.circle")
                    .help(result.failures.map { "\($0.path): \($0.reason)" }.joined(separator: "\n"))
            } else {
                Text("\(cleanup.selectedSize.formattedSize) selected").monospacedDigit()
            }
            Spacer()
            Button("Scan Again") { cleanup.result = nil; Task { await cleanup.scan() } }.disabled(cleanup.isScanning)
            Button("Clear…") { cleanup.result = nil; confirms = true }
                .buttonStyle(.borderedProminent).disabled(cleanup.selected.isEmpty || cleanup.isScanning)
        }
        .controlSize(.large)
    }
}

struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @State private var records: [RemovalRecord] = []
    @State private var failures: [RemovalReport.Failure] = []

    private var history: RemovalHistory { RemovalHistory(layout: model.layout) }

    var body: some View {
        List(records) { record in
            let available = history.restorable(record).count
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name).font(.headline)
                    Text("\(record.date.formatted(date: .abbreviated, time: .shortened))  ·  \(record.items.count + (record.viaFinder?.count ?? 0)) items  ·  \(record.totalSize.formattedSize)")
                        .font(.caption).foregroundStyle(.secondary)
                    if let moved = record.viaFinder, !moved.isEmpty {
                        Text("\(moved.count) items needed a password. Use Put Back in the Trash for those.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if available == 0 { Text("Nothing left to put back here").font(.caption).foregroundStyle(.secondary) }
                Button("Forget") { history.forget(record); reload() }.help("Removes this entry. Files in the Trash stay there.")
                Button("Put Back") {
                    failures = history.restore(record)
                    reload()
                    Task { await model.refresh() }
                }
                .disabled(available == 0)
            }
            .padding(.vertical, 4)
        }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("Nothing removed yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Apps you remove appear here, so you can put them back."))
            }
        }
        .navigationTitle("History")
        .onAppear(perform: reload)
        .alert("Some items were not put back", isPresented: Binding { !failures.isEmpty } set: { if !$0 { failures = [] } }) {
            Button("OK") {}
        } message: { Text(failures.prefix(5).map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }.joined(separator: "\n")) }
    }

    private func reload() { records = history.all() }
}
