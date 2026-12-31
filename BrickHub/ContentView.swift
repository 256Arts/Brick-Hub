import AppIntents
import BrickWorkspace
import SwiftUI

/// The main window: BrickLink sources and the library in the sidebar, the selection in the detail.
struct ContentView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var sceneUndoManager
    @State private var window = WindowModel()
    @SceneStorage("selection") private var storedSelection: SidebarItem?
    @SceneStorage("locations.shelves") private var shelves = false
    @State private var discoveredCollections: Set<InventoryID> = []

    private var collectionIDs: [InventoryID] {
        let ids = workspace.library.items.map(\.id) + workspace.recents.entries.map { InventoryID.recent($0.id) }
        return ids.filter { id in
            if let document = workspace.openDocument(for: id), document.state == .ready {
                return document.purpose == .collection
            }
            return discoveredCollections.contains(id)
        }
    }

    var body: some View {
        splitView
            .inventoryScene(window)
            .task(id: workspace.library.items) {
                let ids = await workspace.localCollections()
                if !Task.isCancelled { discoveredCollections = Set(ids) }
            }
            .focusedSceneValue(\.sceneUndoManager, sceneUndoManager)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .task {
                await workspace.start()
                // A screenshot run's demo library stays out of Spotlight and Shortcuts.
                if !ScreenshotMode.isActive { await BrickHubShortcuts.update(for: workspace) }
            }
            // Inventories opened from Siri, Shortcuts or Spotlight (the first window to see it shows it).
            .onChange(of: workspace.requestedInventory, initial: true) {
                guard let id = workspace.requestedInventory else { return }
                workspace.requestedInventory = nil
                window.selection = .inventory(id)
            }
            .onChange(of: workspace.library.items) {
                guard !ScreenshotMode.isActive else { return }
                Task { await BrickHubShortcuts.update(for: workspace) }
            }
            // The app icon's badge follows the orders to pick, ship or invoice.
            .onChange(of: workspace.actionableOrderCount, initial: true) {
                OrderAlerts.updateBadge(count: workspace.actionableOrderCount)
            }
            // A tapped new-order notification.
            .onChange(of: NotificationRouter.shared.showsOrders, initial: true) {
                guard NotificationRouter.shared.showsOrders else { return }
                NotificationRouter.shared.showsOrders = false
                window.selection = .brickLink(.orders)
            }
            .onChange(of: NotificationRouter.shared.dealID, initial: true) {
                if NotificationRouter.shared.dealID != nil { window.selection = .deals }
            }
            .onAppear { if window.selection == nil { window.selection = storedSelection } }
            .onChange(of: window.selection) { storedSelection = window.selection }
            .onChange(of: shelves) {
                window.selectedLocation = nil
                window.compactColumn = .content
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active { workspace.library.refresh() }
            }
            .screenshotModeStatus()
    }

    /// Order, cart, wanted list and location sections are three columns — sidebar, list, selection — everything else two.
    @ViewBuilder
    private var splitView: some View {
        let personal = window.selection == .collectionLocations
        let ids = collectionIDs
        let collections = personal ? ids.compactMap { workspace.document(for: $0) } : nil
        let canBrowse = personal || workspace.account.isSignedIn
        if canBrowse, let section = window.selection?.listSection, section != .locations || !shelves {
            NavigationSplitView(preferredCompactColumn: $window.compactColumn) {
                SidebarView(window: window, collections: Set(ids))
                    .navigationSplitViewColumnWidth(min: 240, ideal: SidebarView.idealWidth, max: 400)
            } content: {
                Group {
                    switch section {
                    case .orders: OrdersView(kind: .received, window: window)
                    case .placedOrders: OrdersView(kind: .placed, window: window)
                    case .carts: CartsView(window: window)
                    case .locations: LocationsView(window: window, shelves: $shelves, collections: collections)
                    case .wantedLists: WantedListsView(window: window)
                    case .storeInventory, .analytics: EmptyView() // No list column.
                    }
                }
                .id(window.selection)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 480)
            } detail: {
                if section == .locations {
                    LocationDetail(location: window.selectedLocation, collections: collections)
                        .id(window.selectedLocation)
                } else {
                    SourceDetail(section: section, source: window.selectedSource)
                        .id(window.selectedSource)
                }
            }
        } else {
            NavigationSplitView(preferredCompactColumn: Binding {
                window.compactColumn == .content ? .detail : window.compactColumn
            } set: {
                window.compactColumn = $0
            }) {
                SidebarView(window: window, collections: Set(ids))
                    .navigationSplitViewColumnWidth(min: 240, ideal: SidebarView.idealWidth, max: 400)
            } detail: {
                if canBrowse, window.selection?.listSection == .locations, shelves {
                    NavigationStack {
                        LocationsView(window: window, shelves: $shelves, collections: collections)
                            .navigationDestination(for: ShelfDestination.self) { destination in
                                LocationDetail(location: destination.name, collections: collections)
                            }
                    }
                    .id(window.selection)
                } else {
                    DetailView(selection: window.selection)
                }
            }
        }
    }
}

/// What's selected in a list column: an order's page (from which Open as Inventory pushes its lots),
/// or a cart's or wanted list's lots.
private struct SourceDetail: View {
    let section: BrickLinkSection
    let source: BrickLink.Source?
    @State private var path = NavigationPath()

    var body: some View {
        switch source {
        case let .order(orderID):
            NavigationStack(path: $path) {
                OrderView(orderID: orderID) { picking in
                    path.append(OrderInventoryDestination(orderID: orderID, startsPicking: picking))
                }
                .navigationDestination(for: OrderInventoryDestination.self) { destination in
                    InventoryDetail(id: .brickLink(.order(destination.orderID)), startsPicking: destination.startsPicking)
                }
            }
        case let source?:
            InventoryDetail(id: .brickLink(source))
        case nil:
            switch section {
            case .carts: ContentUnavailableView("No Cart Selected", systemImage: section.systemImage)
            case .wantedLists: ContentUnavailableView("No Wanted List Selected", systemImage: section.systemImage)
            default: ContentUnavailableView("No Order Selected", systemImage: section.systemImage)
            }
        }
    }
}

/// Keep edits, currency and undo scoped to the owning inventory, even at a shared address.
private struct LocationDetail: View {
    let location: String?
    let collections: [InventoryDocument]?
    @State private var selectedID: InventoryID?

    var body: some View {
        if let location, let collections {
            let matches = collections.filter { document in
                document.state == .ready && document.inventory.lots.contains { $0.collectionLocation == location }
            }
            if let current = matches.first(where: { $0.id == selectedID }) ?? matches.first {
                InventoryDetail(id: current.id, location: location)
                    .id(current.id)
                    .safeAreaInset(edge: .top) {
                        if matches.count > 1 {
                            Picker("Collection", selection: Binding(get: { current.id }, set: { selectedID = $0 })) {
                                ForEach(matches, id: \.id) { Text($0.title).tag($0.id) }
                            }
                            .pickerStyle(.menu)
                            .padding(.vertical, 6)
                        }
                    }
            } else {
                ContentUnavailableView("No Lots", systemImage: BrickLinkSection.locations.systemImage)
            }
        } else if let location {
            InventoryDetail(id: .brickLink(.store), location: location)
        } else {
            ContentUnavailableView("No Location Selected", systemImage: BrickLinkSection.locations.systemImage)
        }
    }
}

private struct DetailView: View {
    let selection: SidebarItem?
    @Environment(Workspace.self) private var workspace

    var body: some View {
        switch selection {
        case .deals: DealsBrowser()
        case .scale: MinifigScaleView()
        case nil:
            ContentUnavailableView("No Inventory Selected", systemImage: "square.stack.3d.up",
                                   description: Text("Choose an inventory in the sidebar, or open an inventory file."))
        case let .brickLink(section):
            BrickLinkSectionView(section: section)
                .id(section)
        case let .inventory(id):
            NavigationStack { InventoryDetail(id: id) }
                .id(id)
        case .collectionLocations: EmptyView() // Handled by the split view.
        }
    }
}

/// Shows an inventory by id (the main window's detail and inventory windows).
struct InventoryDetail: View {
    let id: InventoryID
    /// Opens in pick mode (an order's Pick button).
    var startsPicking = false
    /// Shows only the lots in this storage location ("" = No Location); Locations' detail.
    var location: String?
    @Environment(Workspace.self) private var workspace

    var body: some View {
        // Opening is idempotent; the workspace keeps one document per inventory.
        if case let .brickLink(source) = id, workspace.brickLinkCopies[source] == nil {
            BrickLinkDownloadView(source: source)
        } else if let document = workspace.document(for: id) {
            InventoryView(document: document, startsPicking: startsPicking, location: location)
                // "This inventory" for Siri and Apple Intelligence.
                .appEntityIdentifier(EntityIdentifier(for: InventoryEntity.self, identifier: id.description))
        } else {
            ContentUnavailableView("Inventory Not Found", systemImage: "questionmark.folder",
                                   description: Text("The file may have been moved or deleted."))
        }
    }
}

/// A BrickLink section in the two-column window: store inventory, analytics, or the sign-in prompt.
/// Signed in, the other sections list in their own column (`ContentView.splitView`).
private struct BrickLinkSectionView: View {
    let section: BrickLinkSection
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window

    var body: some View {
        if !workspace.account.isSignedIn {
            SignInPrompt(section: section, window: window)
        } else if section == .analytics {
            if workspace.account.features.contains(section.requiredFeature) {
                AnalyticsView(account: workspace.account)
            } else {
                ContentUnavailableView("Orders Unavailable", systemImage: section.systemImage)
            }
        } else {
            InventoryDetail(id: .brickLink(.store))
        }
    }
}

extension FocusedValues {
    /// The window's own undo manager, for Undo/Redo when no inventory is shown.
    @Entry var sceneUndoManager: UndoManager?
}

#Preview {
    ContentView()
        .environment(Backend.workspace())
}
