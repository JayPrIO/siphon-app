import SiphonCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Page.allCases, selection: Binding { model.page } set: { if let page = $0 { model.page = page } }) { page in
                Label(page.rawValue, systemImage: page.symbol)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
            .safeAreaInset(edge: .bottom) {
                if !model.hasFullDiskAccess { AccessNotice().padding(10) }
            }
        } detail: {
            switch model.page {
            case .uninstall: UninstallPage()
            case .cleanup: CleanupPage(cleanup: model.cleanup)
            case .history: HistoryPage()
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.drop(urls) }
    }
}

/// Explains Full Disk Access where it matters, instead of blocking the app.
struct AccessNotice: View {
    @State private var showsHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Limited access", systemImage: "lock.fill").font(.callout.weight(.semibold))
            Text("Some leftovers stay hidden until you allow Full Disk Access.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Allow Access…") { showsHelp = true }.controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .sheet(isPresented: $showsHelp) { AccessHelp() }
    }
}

struct AccessHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Allow Full Disk Access").font(.title2.weight(.semibold))
            Text("macOS hides app containers from other apps. Siphon needs this permission to find what an app left there. It never sends anything off your Mac.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                Label("Open System Settings, then Privacy & Security, then Full Disk Access.", systemImage: "1.circle.fill")
                Label("Turn on Siphon. If it is not listed, drag it in from Finder.", systemImage: "2.circle.fill")
                Label("Quit Siphon and open it again.", systemImage: "3.circle.fill")
            }
            HStack {
                Button("Show Siphon in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                Spacer()
                Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open Settings") { AppModel.openFullDiskAccessSettings() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}

struct AppIcon: View {
    let path: String
    var size: CGFloat = 32
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension Int64 {
    var formattedSize: String { formatted(.byteCount(style: .file)) }
}
