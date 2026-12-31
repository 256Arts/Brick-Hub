import BrickWorkspace
import SwiftUI

@main
struct BrickHubApp: App {
    static let mainWindowID = "main"

    // Created once with the app; observable, so views update without wrapping it in @State.
    /// A screenshot run (`-screenshotMode`) gets a throwaway workspace with a seeded library.
    private let workspace = ScreenshotMode.isActive ? ScreenshotMode.workspace() : Backend.workspace()
    #if os(macOS)
    /// Lets AI assistants on this Mac use the workspace (Settings > Assistants).
    private let mcp: MCPService
    #endif
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Before anything else: Siri, Shortcuts and Spotlight can launch the app just to run an intent.
        workspace.registerForAppIntents()
        OrderAlerts.start(workspace)
        if !ScreenshotMode.isActive { AppSettings.applyFeedbackSettings(to: workspace.account) }
        #if os(macOS)
        mcp = MCPService(workspace: workspace)
        if !ScreenshotMode.isActive { AppSettings.applyMCPSettings(to: mcp) }
        // Autosave is debounced and scene phases don't change on Quit: write the last edits now.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [workspace] _ in
            MainActor.assumeIsolated { workspace.saveAllNow() }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            ContentView()
                .environment(workspace)
                .task { await AppSettings.applyCacheSettings(to: workspace) }
        }
        .defaultSize(width: 1280, height: 800)
        // Files opened from Files/Finder go to an existing main window.
        .handlesExternalEvents(matching: ["*"])
        .commands { AppCommands(workspace: workspace) }
        .onChange(of: scenePhase) {
            if scenePhase != .active { Task { await workspace.saveAll() } }
            #if !os(macOS)
            if scenePhase == .background { OrderAlerts.scheduleBackgroundRefresh() }
            #endif
        }
        #if !os(macOS)
        // New orders while the app isn't running (Settings > Notifications).
        .backgroundTask(.appRefresh(OrderAlerts.refreshTaskID)) { [workspace] in
            await OrderAlerts.backgroundRefresh(workspace)
        }
        #endif

        WindowGroup("Inventory", id: "inventory", for: InventoryID.self) { $id in
            if let id {
                InventoryWindow(id: id)
                    .environment(workspace)
            }
        }
        .handlesExternalEvents(matching: [])

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(workspace)
                .environment(mcp)
                .task {
                    await workspace.start()
                    await AppSettings.applyCacheSettings(to: workspace)
                }
        }
        #endif
    }

    /// The 256 Arts links (Help menu on Mac, More menu elsewhere).
    @ViewBuilder
    static func links() -> some View {
        Link(destination: URL(string: "https://www.256arts.com/")!) {
            Label("Developer Website", systemImage: "safari")
        }
        Link(destination: URL(string: "https://www.256arts.com/joincommunity/")!) {
            Label("Join Community", systemImage: "bubble.left.and.bubble.right")
        }
        Link(destination: Backend.repositoryURL) {
            Label("Contribute on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
        }
    }
}

extension Bundle {
    /// The app's name as shown on the Home Screen and in the menu bar (Brick Hub or BrickStock).
    var appName: String {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Brick Hub"
    }
}
