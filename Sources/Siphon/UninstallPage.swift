import SiphonCore
import SwiftUI

struct UninstallPage: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    private var apps: [AppBundle] {
        search.isEmpty ? model.inventory.apps : model.inventory.apps.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        HStack(spacing: 0) {
            appList.frame(width: 270)
            Divider()
            Group {
                if let flow = model.flow { FlowView(flow: flow).id(flow.app.path) } else {
                    ContentUnavailableView("Choose an app", systemImage: "app.dashed",
                                           description: Text("Pick one from the list, or drop it here. You can check every file before anything moves."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Uninstall")
    }

    private var appList: some View {
        VStack(spacing: 0) {
            TextField("Search apps", text: $search).textFieldStyle(.roundedBorder).padding(10)
            List(selection: Binding { model.flow?.app.path } set: { model.select($0) }) {
                if !model.unfinished.isEmpty {
                    Section("Unfinished") {
                        ForEach(model.unfinished.map(\.app)) { app in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name).lineLimit(1)
                                Text("Removed. Leftovers to review").font(.caption).foregroundStyle(.orange)
                            }
                            .padding(.vertical, 2).tag(app.path)
                        }
                    }
                }
                Section(model.unfinished.isEmpty ? "" : "Installed") { ForEach(apps) { appRow($0) } }
            }
            .disabled(model.flow?.isBusy == true)
            .overlay { if model.isLoading { ProgressView() } }
        }
    }

    private func appRow(_ app: AppBundle) -> some View {
        HStack(spacing: 10) {
            AppIcon(path: app.path)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).lineLimit(1)
                HStack(spacing: 4) {
                    if let size = model.sizes[app.path] { Text(size.formattedSize) }
                    if model.homebrew.cask(for: app) != nil { Text("Homebrew") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2).tag(app.path)
    }
}

struct FlowView: View {
    @Bindable var flow: UninstallFlow
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            header.padding(20)
            Divider()
            switch flow.stage {
            case .scanning: centered("Looking for files…")
            case .working(let step): centered(step)
            case .review: review
            case .finished: FinishedView(flow: flow)
            }
        }
        .sheet(isPresented: $flow.showsBrew) { BrewSheet(flow: flow).interactiveDismissDisabled(flow.isBrewRunning) }
        .alert("Quit \(flow.app.name)?", isPresented: $flow.showsQuit) {
            Button("Quit and Continue") { flow.quitAndContinue() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It has to be closed before it can be removed. Save your work first.") }
        .alert("Could not continue", isPresented: Binding { flow.problem != nil } set: { if !$0 { flow.problem = nil } }) {
            Button("OK") {}
        } message: { Text(flow.problem ?? "") }
    }

    private var header: some View {
        HStack(spacing: 14) {
            AppIcon(path: flow.app.path, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(flow.app.name).font(.title2.weight(.semibold))
                Text([flow.app.version.map { "Version \($0)" }, flow.app.bundleID].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
        }
    }

    private func centered(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var review: some View {
        VStack(spacing: 0) {
            if flow.needsBrew, let cask = flow.cask {
                notice("Installed with Homebrew as “\(cask.token)”. Homebrew removes the app first, then Siphon clears what it leaves behind.", symbol: "mug")
            } else if !flow.isAppInstalled {
                notice(flow.leftovers.isEmpty ? "The app is gone and left nothing behind." : "The app is gone, but these files were left behind. Move them to the Trash to finish.", symbol: "checkmark.circle")
            }
            if !flow.unreadable.isEmpty, !model.hasFullDiskAccess {
                notice("macOS blocked \(flow.unreadable.count) folders, so this list may be incomplete. Allow Full Disk Access to see everything.", symbol: "lock")
            }
            LeftoverList(flow: flow)
            Divider()
            footer.padding(16)
        }
    }

    private func notice(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.quaternary.opacity(0.4))
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(summary).font(.callout.weight(.medium)).monospacedDigit()
                if flow.isAppInstalled {
                    Toggle("Also reset its privacy permissions", isOn: $flow.resetsPermissions).font(.callout)
                }
            }
            Spacer()
            if flow.needsBrew {
                Button("Uninstall with Homebrew…") { flow.startBrew() }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                if !flow.isAppInstalled { Button("Keep These Files") { flow.keepLeftovers() }.controlSize(.large) }
                Button("Move to Trash") { flow.startRemoval() }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(!flow.isAppInstalled && flow.selected.isEmpty)
            }
        }
    }

    private var summary: String {
        let count = flow.selectedItems.count
        let files = count == 1 ? "1 item" : "\(count) items"
        return (flow.isAppInstalled ? "The app and \(files)" : files) + ", \(flow.selectedSize.formattedSize)"
    }
}

struct LeftoverList: View {
    @Bindable var flow: UninstallFlow
    @Environment(AppModel.self) private var model
    @State private var showsPossible = false

    var body: some View {
        List {
            section("Belongs to this app", items(.certain))
            section("Probably related", items(.likely), note: "Not selected for you. Check these before adding them.")
            let possible = items(.possible)
            if !possible.isEmpty {
                Section {
                    if showsPossible { rows(possible) }
                } header: {
                    Button(showsPossible ? "Hide weak matches" : possible.count == 1 ? "Show 1 weak match" : "Show \(possible.count) weak matches") {
                        showsPossible.toggle()
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .overlay {
            if flow.leftovers.isEmpty {
                ContentUnavailableView("No leftovers found", systemImage: "checkmark.circle",
                                       description: Text(flow.isAppInstalled ? "Only the app itself will be removed." : "Nothing else to remove."))
            }
        }
    }

    private func items(_ confidence: Confidence) -> [Leftover] { flow.leftovers.filter { $0.confidence == confidence } }

    @ViewBuilder
    private func section(_ title: String, _ items: [Leftover], note: String? = nil) -> some View {
        if !items.isEmpty {
            Section {
                rows(items)
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    // Items with a warning are only ever ticked one at a time.
                    let paths = items.filter { !$0.isShared && !$0.mayHoldDocuments }.map(\.path)
                    let isOn = flow.selected.isSuperset(of: paths)
                    Button(isOn ? "Deselect All" : "Select All") {
                        if isOn { flow.selected.subtract(items.map(\.path)) } else { flow.selected.formUnion(paths) }
                    }
                    .buttonStyle(.link).disabled(paths.isEmpty)
                }
            } footer: {
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// Crash reports can run to dozens, so they share one row.
    @ViewBuilder
    private func rows(_ items: [Leftover]) -> some View {
        let crashes = items.filter { !$0.isShared && $0.evidence.contains { $0.kind == .crashReport } }
        let isGrouped = crashes.count > 2
        ForEach(isGrouped ? items.filter { !crashes.contains($0) } : items) { row($0) }
        if isGrouped {
            toggle(crashes) {
                Text("\(crashes.count) crash reports")
                Text("Written by macOS when this app crashed").font(.caption).foregroundStyle(.secondary)
            }
            .help(crashes.map { model.display($0.path) }.joined(separator: "\n"))
        }
    }

    private func row(_ item: Leftover) -> some View {
        toggle([item]) {
            Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Text(model.display((item.path as NSString).deletingLastPathComponent) + "  ·  " + (item.evidence.first?.reason ?? ""))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if item.isShared { warning("Another installed app may use this too") }
            if item.mayHoldDocuments { warning("May hold documents you created") }
        }
        .help(([model.display(item.path)] + item.evidence.map(\.reason)).joined(separator: "\n"))
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
        }
    }

    private func toggle(_ items: [Leftover], @ViewBuilder label: () -> some View) -> some View {
        let paths = items.map(\.path)
        let label = VStack(alignment: .leading, spacing: 2, content: label)
        return Toggle(isOn: Binding { flow.selected.isSuperset(of: paths) } set: {
            if $0 { flow.selected.formUnion(paths) } else { flow.selected.subtract(paths) }
        }) {
            HStack(alignment: .firstTextBaseline) {
                label
                Spacer()
                if items.contains(where: \.needsAdmin) {
                    Image(systemName: "lock").foregroundStyle(.secondary).help("Needs an administrator password")
                        .accessibilityLabel("Needs an administrator password")
                }
                Text(paths.reduce(0) { $0 + (flow.sizes[$1] ?? 0) }.formattedSize).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .toggleStyle(.checkbox)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
    }
}

struct BrewSheet: View {
    @Bindable var flow: UninstallFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall with Homebrew").font(.title2.weight(.semibold))
            Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !flow.brewAlsoRemoves.isEmpty {
                Label("This also removes \(flow.brewAlsoRemoves.formatted(.list(type: .and))).", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text(flow.cask?.uninstallCommand ?? "")
                .font(.callout.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            if flow.isBrewRunning || flow.isWaitingForTerminal {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(flow.isBrewRunning ? "Homebrew is working…" : "Finish in Terminal. Siphon continues by itself.")
                }
            }
            if let problem = flow.brewProblem {
                ScrollView { Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 90)
            }
            HStack {
                Button("Cancel") { flow.cancelBrew() }.keyboardShortcut(.cancelAction).disabled(flow.isBrewRunning)
                Spacer()
                Button("I’ve Uninstalled It") { Task { await flow.finishBrew() } }.disabled(flow.isBrewRunning)
                Button(flow.brewNeedsTerminal ? "Open Terminal" : "Uninstall") { flow.runBrew() }
                    .keyboardShortcut(.defaultAction).disabled(flow.isBrewRunning || flow.isWaitingForTerminal)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private var explanation: String {
        (flow.brewNeedsTerminal
            ? "Homebrew needs your password for this app. Siphon opens Terminal so you type it there, and never sees it."
            : "Homebrew removes the app and updates its own records. You can review the leftovers afterwards.")
            + " Homebrew deletes the app instead of using the Trash, so History cannot put it back."
    }
}

struct FinishedView: View {
    let flow: UninstallFlow
    @Environment(AppModel.self) private var model

    var body: some View {
        let report = flow.report ?? RemovalReport()
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: report.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 44)).foregroundStyle(report.failures.isEmpty ? .green : .orange)
                Text(title(report)).font(.title2.weight(.semibold))
                Text(report.removed.isEmpty ? "Nothing was changed."
                    : "\(report.removed.count == 1 ? "1 item is" : "\(report.removed.count) items are") in the Trash. Empty it to free the space, or use History to put things back.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !report.failures.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.failures, id: \.self) { failure in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.display(failure.path)).lineLimit(1).truncationMode(.middle)
                                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
                }
                HStack {
                    if !flow.leftovers.isEmpty { Button("Review \(flow.leftovers.count) Remaining") { flow.stage = .review } }
                    Button("Done") { model.select(nil) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(30).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
    }

    private func title(_ report: RemovalReport) -> String {
        if flow.isAppInstalled { return "\(flow.app.name) was not removed" }
        return report.failures.isEmpty ? "\(flow.app.name) is gone" : "\(flow.app.name) is gone, but some files remain"
    }
}
