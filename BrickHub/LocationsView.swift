import BrickWorkspace
import SwiftUI
import UniformTypeIdentifiers

/// A storage location and the lots whose remarks name it. Store lots can count at multiple locations;
/// a collection lot has one exact address. "" is No Location.
nonisolated struct StoreLocation: Identifiable, Sendable {
    let name: String
    var lotCount = 0
    var quantity = 0
    /// The condition of all its lots; nil when they differ (shown as "Mixed") or it has none.
    var condition: BrickLink.Condition?
    var hasMixedCondition = false
    /// Its biggest lots (by quantity) with a picture, one per item and color, at most `maxPreviewCount`;
    /// Split View uses the adaptive count; Shelves uses a fixed cap.
    var previews: [BrickLink.Lot] { previews(limit: previewCount) }
    func previews(limit: Int) -> [BrickLink.Lot] { ranked.prefix(limit).map(\.lot) }
    var previewCount = StoreLocation.targetPreviewCount
    private var ranked: [(key: BrickLink.Picture.Key, lot: BrickLink.Lot)] = []

    init(name: String) { self.name = name }

    var id: String { name }

    @MainActor var conditionTitle: LocalizedStringKey? {
        if hasMixedCondition { return "Mixed" }
        return condition?.title
    }

    static let targetPreviewCount = 5
    static let maxPreviewCount = 8

    /// Previews scale with a location's lot count on a log scale between the smallest and largest location, centered
    /// on 5: a narrow spread (49…51 lots) gives 4…6, a wide one (4…250) gives 1…8. Never more than 8, never fewer than 1.
    static func previewCount(lots: Int, min: Int, max: Int) -> Int {
        guard min > 0, max > min, lots > 0 else { return targetPreviewCount }
        let t = log(Double(lots) / Double(min)) / log(Double(max) / Double(min))
        let spread = Swift.min(4, Swift.max(1, 1 + log2(Double(max) / Double(min)) / 2))
        let count = Double(targetPreviewCount) - spread + t * 2 * spread
        return Swift.min(maxPreviewCount, Swift.max(1, Int(count.rounded())))
    }

    static func all(in lots: [BrickLink.Lot], purpose: BrickLink.InventoryPurpose = .store, separator: String) -> [StoreLocation] {
        var byName: [String: StoreLocation] = [:]
        for lot in lots {
            let locations = lot.locations(for: purpose, separator: separator)
            let key = lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) }
            for name in locations.isEmpty ? [""] : locations {
                byName[name, default: StoreLocation(name: name)].lotCount += 1
                byName[name]!.quantity += lot.quantity
                byName[name]!.addCondition(lot.condition)
                if let key { byName[name]!.addPreview(lot, key: key) }
            }
        }
        let counts = byName.values.map(\.lotCount)
        if let low = counts.min(), let high = counts.max() {
            for name in byName.keys {
                byName[name]!.previewCount = previewCount(lots: byName[name]!.lotCount, min: low, max: high)
            }
        }
        return Array(byName.values)
    }

    private var seenCondition = false
    private mutating func addCondition(_ new: BrickLink.Condition) {
        if !seenCondition { condition = new; seenCondition = true } else if condition != new { condition = nil; hasMixedCondition = true }
    }

    private mutating func addPreview(_ lot: BrickLink.Lot, key: BrickLink.Picture.Key) {
        if let same = ranked.firstIndex(where: { $0.key == key }) {
            guard ranked[same].lot.quantity < lot.quantity else { return }
            ranked.remove(at: same)
        } else if ranked.count == Self.maxPreviewCount {
            guard let smallest = ranked.last, smallest.lot.quantity < lot.quantity else { return }
            ranked.removeLast()
        }
        ranked.insert((key, lot), at: ranked.firstIndex { $0.lot.quantity < lot.quantity } ?? ranked.endIndex)
    }
}

/// How Locations sorts.
enum LocationSort: String, CaseIterable, Identifiable {
    case name, lots, quantity

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .lots: "Lots"
        case .quantity: "Total Quantity"
        }
    }

    /// Names A to Z; biggest first (ties by name).
    func areInIncreasingOrder(_ a: StoreLocation, _ b: StoreLocation) -> Bool {
        let byName = a.name.localizedStandardCompare(b.name) == .orderedAscending
        return switch self {
        case .name: byName
        case .lots: a.lotCount == b.lotCount ? byName : a.lotCount > b.lotCount
        case .quantity: a.quantity == b.quantity ? byName : a.quantity > b.quantity
        }
    }
}

/// The store owns a split-view selection and can refresh from BrickLink.
struct LocationsView: View {
    @Bindable var window: WindowModel
    @Binding var shelves: Bool
    @Environment(Workspace.self) private var workspace
    @AppStorage("locations.shelfDisplay") private var displayData = Data()
    @AppStorage(AppSettings.shelfLayout) private var layoutData = Data()

    var body: some View {
        if workspace.brickLinkCopies[.store] == nil {
            BrickLinkDownloadView(source: .store, title: String(localized: "Locations"))
        } else if let document = workspace.document(for: .brickLink(.store)) {
            InventoryLocations(document: document, shelves: $shelves, displayData: $displayData,
                               layoutData: $layoutData, selection: $window.selectedLocation)
                .refreshable { await refresh() }
                .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        }
    }

    private func refresh() async { _ = try? await workspace.refresh(.store) }
}

/// Both representations push the collection's lots on its own stack. Neither touches the store selection.
struct CollectionLocationsView: View {
    let id: InventoryID
    @Environment(Workspace.self) private var workspace
    @SceneStorage("collection.locations.shelves") private var shelves = false
    @AppStorage("collection.locations.shelfDisplay") private var displayData = Data()
    @AppStorage(AppSettings.collectionShelfLayout) private var layoutData = Data()

    var body: some View {
        if let document = workspace.document(for: id) {
            switch document.state {
            case .loading:
                ProgressView("Loading…")
            case let .failed(message):
                ContentUnavailableView("Can’t Open Inventory", systemImage: "exclamationmark.triangle", description: Text(message))
            case .ready where document.purpose == .collection:
                InventoryLocations(document: document, shelves: $shelves, displayData: $displayData, layoutData: $layoutData, selection: nil)
                    .navigationSubtitle(document.title)
                    .navigationDestination(for: ShelfDestination.self) { destination in
                        InventoryDetail(id: id, location: destination.name)
                    }
            case .ready:
                ContentUnavailableView("Not a Collection", systemImage: BrickLinkSection.locations.systemImage)
            }
        } else {
            ContentUnavailableView("Inventory Not Found", systemImage: "questionmark.folder")
        }
    }
}

private struct LocationLabelRequest: Identifiable {
    let id = UUID()
    let location: String?
}

/// No Location leads the list when there are unplaced lots. A nil selection uses stack navigation.
private struct InventoryLocations: View {
    let document: InventoryDocument
    @Binding var shelves: Bool
    @Binding var displayData: Data
    @Binding var layoutData: Data
    let selection: Binding<String?>?
    @State private var configuring = false
    @AppStorage("locations.sort") private var sort = LocationSort.name
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @State private var locations: [StoreLocation]?
    @State private var printing: LocationLabelRequest?

    private var shelfDisplay: ShelfDisplay {
        var display = (try? JSONDecoder().decode(ShelfDisplay.self, from: displayData)) ?? .init()
        display.showAllByDefault = document.purpose == .collection
        return display
    }

    var body: some View {
        let all = locations ?? []
        let unplaced = all.first { $0.name.isEmpty }
        let named = all.filter { !$0.name.isEmpty }.sorted(by: (shelves ? LocationSort.name : sort).areInIncreasingOrder)
        let layout = (try? JSONDecoder().decode(BrickLink.ShelfLayout.self, from: layoutData)) ?? .init()
        let display = shelfDisplay
        Group {
            if shelves {
                ShelfView(locations: named.filter { display.includes($0.name) }, unplaced: unplaced,
                          layout: layout, paged: display.paged)
            } else {
                LocationList(rows: (unplaced.map { [$0] } ?? []) + named, selection: selection,
                             separator: separator, printing: $printing)
            }
        }
        .sheet(isPresented: $configuring) {
            ShelfSettings(names: named.map(\.name), draft: layout, display: display) { updated, options in
                if let data = try? JSONEncoder().encode(updated) { layoutData = data }
                if let data = try? JSONEncoder().encode(options) { displayData = data }
            }
        }
        .overlay {
            if locations?.isEmpty == true {
                ContentUnavailableView("No Lots", systemImage: BrickLinkSection.locations.systemImage,
                                       description: Text("This inventory has no lots."))
            } else if locations == nil {
                ProgressView()
            }
        }
        .focusedSceneValue(document)
        .environment(document)
        .navigationTitle("Locations")
        .sheet(item: $printing) { request in
            PrintSheet(locationsIn: document, only: request.location)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("View", systemImage: shelves ? "square.grid.3x3" : selection == nil ? "list.bullet" : "sidebar.leading") {
                    Picker("View", selection: $shelves) {
                        if selection == nil { Label("List", systemImage: "list.bullet").tag(false) }
                        else { Label("Split View", systemImage: "sidebar.leading").tag(false) }
                        Label("Shelves", systemImage: "square.grid.3x3").tag(true)
                    }
                    .pickerStyle(.inline)
                    Button("Shelf Layout…", systemImage: "slider.horizontal.3") { configuring = true }
                        .disabled(named.isEmpty)
                }
                Menu("More", systemImage: "ellipsis") {
                    Button("Print Location Labels…", systemImage: "printer") { printing = LocationLabelRequest(location: nil) }
                        .disabled(document.state != .ready || named.isEmpty)
                    if !shelves { SortMenu(selection: $sort) { Text($0.title) } }
                }
            }
        }
        .task(id: [document.revision.description, separator, "\(document.state == .ready)"]) {
            guard document.state == .ready else { return }
            let updated = await Self.locations(in: document.inventory, separator: separator)
            guard !Task.isCancelled else { return }
            if document.purpose != .collection, shelves, layoutData.isEmpty, locations == nil, updated.contains(where: { !$0.name.isEmpty }) {
                configuring = true
            }
            locations = updated
        }
    }

    @concurrent
    private static func locations(in inventory: BrickLink.Inventory, separator: String) async -> [StoreLocation] {
        StoreLocation.all(in: inventory.lots, purpose: inventory.purpose, separator: separator)
    }
}

private struct LocationList: View {
    let rows: [StoreLocation]
    let selection: Binding<String?>?
    let separator: String
    @Binding var printing: LocationLabelRequest?
    @Environment(InventoryDocument.self) private var document
    @Environment(WindowModel.self) private var window
    @State private var renaming: String?
    @State private var pendingMerge: (from: String, into: String)?

    var body: some View {
        List(rows, selection: selection) { location in
            LocationRow(location: location, navigates: selection == nil, renaming: $renaming) {
                rename(location.name, to: $0)
            }
            .contextMenu {
                if !location.name.isEmpty {
                    Button("Print Location Label…", systemImage: "printer") { printing = LocationLabelRequest(location: location.name) }
                        .disabled(document.state != .ready)
                    Button("Rename", systemImage: "pencil") { renaming = location.name }
                        .disabled(document.state != .ready)
                }
            }
        }
        .renameAction {
            if let name = selection?.wrappedValue, !name.isEmpty { renaming = name }
        }

        // Two-line rows: macOS lists otherwise keep single-line row heights.
        .environment(\.defaultMinListRowHeight, 44)
        .confirmationDialog("Merge Locations?", item: $pendingMerge) { merge in
            Button("Merge") { rename(merge.from, to: merge.into, confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: { merge in
            Text("“\(merge.into)” already exists. Renaming “\(merge.from)” to it moves all its lots into “\(merge.into)”.")
        }
    }

    /// Renames the location in every lot's remarks (one undo step). An existing name merges the two, after asking
    /// (`confirmed`).
    private func rename(_ location: String, to newName: String, confirmed: Bool = false) {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard document.state == .ready, !location.isEmpty, !newName.isEmpty, newName != location else { return }
        if !confirmed, rows.contains(where: { $0.name == newName }) {
            pendingMerge = (location, newName)
            return
        }
        let purpose = document.purpose
        let trimmedSeparator = separator.trimmingCharacters(in: .whitespacesAndNewlines)
        if purpose != .collection, trimmedSeparator.isEmpty ? newName.contains(where: \.isWhitespace) : newName.contains(trimmedSeparator) {
            window.error = .init(title: "Can’t Rename Location", message: String(localized: "A location name can’t contain “\(trimmedSeparator.isEmpty ? " " : trimmedSeparator)”, which separates locations in remarks."))
            return
        }
        let ids = Set(document.inventory.lots.lazy.filter { $0.isIn(location: location, separator: separator, purpose: purpose) }.map(\.id))
        do {
            _ = try document.apply(document.updateEdit(ids, actionName: String(localized: "Rename Location")) { lot in
                if purpose == .collection { lot.collectionLocation = newName }
                else { lot.renameLocation(location, to: newName, separator: separator) }
            })
            if selection?.wrappedValue == location { selection?.wrappedValue = newName }
        } catch {
            window.error = .init(title: "Can’t Rename Location", message: error.localizedDescription)
        }
    }
}

/// Shared by list rows and shelf cells. Drops only move lots within the originating inventory revision.
struct LocationDropTarget: ViewModifier {
    let destination: String
    @Environment(InventoryDocument.self) private var document
    @Environment(WindowModel.self) private var window
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content.dropDestination(for: LotReference.self, isEnabled: document.state == .ready) { references, _ in
            move(references)
        }
        .onDropSessionUpdated { session in
            isTargeted = session.phase == .entering || session.phase == .active
        }
        .background {
            if isTargeted { RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.25)) }
        }
    }

    private func move(_ references: [LotReference]) {
        guard document.state == .ready, references.allSatisfy({ $0.inventory == document.id && $0.revision == document.revision }) else { return }
        let ids = Set(references.flatMap(\.lots))
        guard !ids.isEmpty else { return }
        do {
            if document.purpose == .collection {
                try document.apply(.moveToLocation(lots: ids, to: destination))
            } else if document.id == .brickLink(.store) {
                let separator = UserDefaults.standard.string(forKey: AppSettings.tagSeparator) ?? BrickLink.Lot.tagSeparator
                let sources = Dictionary(references.flatMap { reference in reference.lots.map { ($0, reference.from) } }) { first, _ in first }
                try document.apply(document.updateEdit(ids, actionName: String(localized: "Move to Location")) { lot in
                    lot.moveLocation(from: sources[lot.id] ?? nil, to: destination, separator: separator)
                })
            }
        } catch {
            window.error = .init(title: "Can’t Move Lots", message: error.localizedDescription)
        }
    }
}

private struct LocationRow: View {
    let location: StoreLocation
    let navigates: Bool
    @Binding var renaming: String?
    let rename: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool { renaming == location.name && !location.name.isEmpty }

    var body: some View {
        HStack {
            if navigates && !isRenaming {
                NavigationLink(value: ShelfDestination(name: location.name)) { label }
            } else {
                label
            }
        }
        .modifier(LocationDropTarget(destination: location.name))
    }

    private var label: some View {
        HStack {
            text
            Spacer(minLength: 8)
            LotPreviewStack(lots: location.previews)
        }
        .contentShape(.rect)
    }

    private var conditionText: Text {
        if let title = location.conditionTitle { return Text(" · \(Text(title))") }
        return Text("")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRenaming {
                TextField("Name", text: $draft)
                    .fontWeight(.medium)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onAppear {
                        draft = location.name
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if !isFocused { commit() } }
            } else {
                Text(FilterToken.locationName(location.name))
                    .fontWeight(.medium)
                    .foregroundStyle(location.name.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
            }
            Text("^[\(location.lotCount) lot](inflect: true) · ^[\(location.quantity) item](inflect: true)\(conditionText)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

extension LocationRow {
    private func commit() {
        guard isRenaming else { return }
        renaming = nil
        if draft != location.name { rename(draft) }
    }
}

/// A location's biggest lots as overlapping pictures, the first on top.
struct LotPreviewStack: View {
    let lots: [BrickLink.Lot]
    var size: CGFloat = 34

    var body: some View {
        HStack(spacing: -size * 14 / 34) {
            ForEach(Array(lots.enumerated()), id: \.element.id) { index, lot in
                LotPicture(item: lot.item, color: lot.color)
                    .frame(width: size, height: size)
                    // Follows the picture's outline: separates overlapping parts without a tile behind them.
                    .shadow(color: .black.opacity(0.25), radius: 1.5, x: 1)
                    .zIndex(Double(lots.count - index))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Lots dragged onto a location, with the address their view was fixed to, if any. In-app only.
nonisolated struct LotReference: Codable, Transferable, Sendable {
    let inventory: InventoryID
    let revision: Int
    let lots: [BrickLink.Lot.ID]
    var from: String?

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: Self.self, contentType: .lotReference)
            .visibility(.ownProcess)
    }
}

extension UTType {
    nonisolated static let lotReference = UTType(exportedAs: "\(Bundle.main.bundleIdentifier ?? "com.256arts.brickhub").lot-reference")
}

extension InventoryViewModel {
    var dragsToLocations: Bool {
        canEditLots && !isPicking && (document.id == .brickLink(.store) || document.purpose == .collection)
    }
}
