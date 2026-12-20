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

    static func all(in lots: some Sequence<BrickLink.Lot>, purpose: BrickLink.InventoryPurpose = .store, separator: String) -> [StoreLocation] {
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

/// A nil collection scope browses the BrickLink store instead.
struct LocationsView: View {
    @Bindable var window: WindowModel
    @Binding var shelves: Bool
    let collections: [InventoryDocument]?
    @Environment(Workspace.self) private var workspace
    @AppStorage("locations.shelfDisplay") private var displayData = Data()
    @AppStorage(AppSettings.shelfLayout) private var layoutData = Data()
    @AppStorage("collection.locations.shelfDisplay") private var collectionDisplay = Data()
    @AppStorage(AppSettings.collectionShelfLayout) private var collectionLayout = Data()

    var body: some View {
        if let collections {
            if let failure = collections.compactMap({ document -> String? in
                if case let .failed(message) = document.state { return message }
                return nil
            }).first {
                ContentUnavailableView("Can’t Open Inventory", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else if collections.isEmpty {
                ContentUnavailableView("No Collections", systemImage: "archivebox")
            } else if collections.allSatisfy({ $0.state == .ready && $0.purpose == .collection }) {
                InventoryLocations(documents: collections, purpose: .collection, shelves: $shelves, displayData: $collectionDisplay,
                                   layoutData: $collectionLayout, selection: $window.selectedLocation)
            } else {
                ProgressView("Loading…")
            }
        } else if workspace.brickLinkCopies[.store] == nil {
            BrickLinkDownloadView(source: .store, title: String(localized: "Locations"))
        } else if let document = workspace.document(for: .brickLink(.store)) {
            InventoryLocations(documents: [document], purpose: .store, shelves: $shelves, displayData: $displayData,
                               layoutData: $layoutData, selection: $window.selectedLocation)
                .refreshable { await refresh() }
                .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        }
    }

    private func refresh() async { _ = try? await workspace.refresh(.store) }
}

private extension EnvironmentValues {
    @Entry var locationDocuments: [InventoryDocument] = []
}

private struct LocationLabelRequest: Identifiable {
    let id = UUID()
    let location: String?
}

/// No Location leads the list when there are unplaced lots.
private struct InventoryLocations: View {
    let documents: [InventoryDocument]
    let purpose: BrickLink.InventoryPurpose
    @Binding var shelves: Bool
    @Binding var displayData: Data
    @Binding var layoutData: Data
    @Binding var selection: String?
    @State private var configuring = false
    @AppStorage("locations.sort") private var sort = LocationSort.name
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @State private var locations: [StoreLocation]?
    @State private var printing: LocationLabelRequest?

    private var shelfDisplay: ShelfDisplay {
        var display = (try? JSONDecoder().decode(ShelfDisplay.self, from: displayData)) ?? .init()
        display.showAllByDefault = purpose == .collection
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
                LocationList(rows: (unplaced.map { [$0] } ?? []) + named, selection: $selection,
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
                                       description: Text("There are no lots to show."))
            } else if locations == nil {
                ProgressView()
            }
        }
        .focusedSceneValue(documents.count == 1 ? documents.first : nil)
        .environment(\.locationDocuments, documents)
        .navigationTitle("Locations")
        .sheet(item: $printing) { request in
            PrintSheet(locationsIn: documents, only: request.location)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("View", systemImage: shelves ? "square.grid.3x3" : "sidebar.leading") {
                    Picker("View", selection: $shelves) {
                        Label("Split View", systemImage: "sidebar.leading").tag(false)
                        Label("Shelves", systemImage: "square.grid.3x3").tag(true)
                    }
                    .pickerStyle(.inline)
                    Button("Shelf Layout…", systemImage: "slider.horizontal.3") { configuring = true }
                        .disabled(named.isEmpty)
                }
                Menu("More", systemImage: "ellipsis") {
                    Button("Print Location Labels…", systemImage: "printer") { printing = LocationLabelRequest(location: nil) }
                        .disabled(named.isEmpty)
                    if !shelves { SortMenu(selection: $sort) { Text($0.title) } }
                }
            }
        }
        .task(id: documents.map { Input(id: $0.id, revision: $0.revision, state: $0.state, separator: separator) }) {
            guard documents.allSatisfy({ $0.state == .ready }) else { return }
            let updated = await Self.locations(in: documents.map(\.inventory), purpose: purpose, separator: separator)
            guard !Task.isCancelled else { return }
            if purpose != .collection, shelves, layoutData.isEmpty, locations == nil, updated.contains(where: { !$0.name.isEmpty }) {
                configuring = true
            }
            locations = updated
        }
    }

    private struct Input: Equatable {
        let id: InventoryID
        let revision: Int
        let state: InventoryDocument.State
        let separator: String
    }

    @concurrent
    private static func locations(in inventories: [BrickLink.Inventory], purpose: BrickLink.InventoryPurpose, separator: String) async -> [StoreLocation] {
        StoreLocation.all(in: inventories.lazy.flatMap(\.lots), purpose: purpose, separator: separator)
    }
}

private struct LocationList: View {
    let rows: [StoreLocation]
    @Binding var selection: String?
    let separator: String
    @Binding var printing: LocationLabelRequest?
    @Environment(\.locationDocuments) private var documents
    @Environment(WindowModel.self) private var window
    @State private var renaming: String?
    @State private var pendingMerge: (from: String, into: String)?

    var body: some View {
        List(rows, selection: $selection) { location in
            LocationRow(location: location, renaming: $renaming) {
                rename(location.name, to: $0)
            }
            .contextMenu {
                if !location.name.isEmpty {
                    Button("Print Location Label…", systemImage: "printer") { printing = LocationLabelRequest(location: location.name) }
                    Button("Rename", systemImage: "pencil") { renaming = location.name }
                }
            }
        }
        .renameAction {
            if let name = selection, !name.isEmpty { renaming = name }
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

    /// Renames the location in every lot's remarks (one undo step per document). An existing name merges the two, after asking
    /// (`confirmed`).
    private func rename(_ location: String, to newName: String, confirmed: Bool = false) {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let purpose = documents.first?.purpose, documents.allSatisfy({ $0.state == .ready && $0.purpose == purpose }),
              !location.isEmpty, !newName.isEmpty, newName != location else { return }
        if !confirmed, rows.contains(where: { $0.name == newName }) {
            pendingMerge = (location, newName)
            return
        }
        let trimmedSeparator = separator.trimmingCharacters(in: .whitespacesAndNewlines)
        if purpose != .collection, trimmedSeparator.isEmpty ? newName.contains(where: \.isWhitespace) : newName.contains(trimmedSeparator) {
            window.error = .init(title: "Can’t Rename Location", message: String(localized: "A location name can’t contain “\(trimmedSeparator.isEmpty ? " " : trimmedSeparator)”, which separates locations in remarks."))
            return
        }
        do {
            for document in documents {
                let ids = Set(document.inventory.lots.lazy.filter { $0.isIn(location: location, separator: separator, purpose: purpose) }.map(\.id))
                guard !ids.isEmpty else { continue }
                try document.apply(document.updateEdit(ids, actionName: String(localized: "Rename Location")) { lot in
                    if purpose == .collection { lot.collectionLocation = newName }
                    else { lot.renameLocation(location, to: newName, separator: separator) }
                })
            }
            if selection == location { selection = newName }
        } catch {
            window.error = .init(title: "Can’t Rename Location", message: error.localizedDescription)
        }
    }
}

/// Shared by list rows and shelf cells. Drops only move lots within the originating inventory revision.
struct LocationDropTarget: ViewModifier {
    let destination: String
    @Environment(\.locationDocuments) private var documents
    @Environment(WindowModel.self) private var window
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content.dropDestination(for: LotReference.self, isEnabled: !documents.isEmpty) { references, _ in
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
        guard let document = documents.first(where: { $0.id == references.first?.inventory }), document.state == .ready,
              references.allSatisfy({ $0.inventory == document.id && $0.revision == document.revision }) else { return }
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
    @Binding var renaming: String?
    let rename: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool { renaming == location.name && !location.name.isEmpty }

    var body: some View {
        HStack {
            text
            Spacer(minLength: 8)
            LotPreviewStack(lots: location.previews)
        }
        .contentShape(.rect)
        .modifier(LocationDropTarget(destination: location.name))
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
