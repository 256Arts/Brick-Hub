import BrickWorkspace
import SwiftUI

/// What the catalog sheet was opened for.
enum CatalogTask: Identifiable, Hashable {
    case addItems
    /// "Change Item" / "Change Color" of these lots.
    case changeItem(Set<BrickLink.Lot.ID>)
    case changeColor(Set<BrickLink.Lot.ID>)
    /// "Part Out" these lots: replace them with their parts.
    case partOut(Set<BrickLink.Lot.ID>)
    case bagLabels(BagLabelSet)

    var id: Self { self }
}

extension View {
    /// Presents the catalog browser for `task` (the inventory view and the lot editor each have one).
    func catalogSheet(_ task: Binding<CatalogTask?>, model: InventoryViewModel) -> some View {
        sheet(item: task) { task in
            switch task {
            case .addItems: AddItemsView(model: model)
            case let .changeItem(ids): ChangeItemView(model: model, ids: ids)
            case let .changeColor(ids): ChangeColorView(model: model, ids: ids)
            case let .partOut(ids): PartOutView(model: model, source: .lots(ids))
            case let .bagLabels(set): BagLabelSheet(set: set)
            }
        }
    }
}

extension InventoryViewModel {
    func labelSet(for ids: Set<BrickLink.Lot.ID>) -> BagLabelSet? {
        guard ids.count == 1, let id = ids.first, let lot = row(for: id)?.lot,
              lot.itemTypeID == "S", !lot.itemID.isEmpty else { return nil }
        return BagLabelSet(id: lot.itemID, name: lot.itemName)
    }

    /// The item shared by all `ids` (nil when mixed or unresolved).
    func commonItem(of ids: Set<BrickLink.Lot.ID>) -> BrickLink.Item? {
        let items = Set(document.inventory.lots.lazy.filter { ids.contains($0.id) }.map(\.item))
        return items.count == 1 ? items.first ?? nil : nil
    }

    func commonColor(of ids: Set<BrickLink.Lot.ID>) -> BrickLink.Color? {
        let colors = Set(document.inventory.lots.lazy.filter { ids.contains($0.id) }.map(\.color))
        return colors.count == 1 ? colors.first ?? nil : nil
    }

    /// Change Color only makes sense when some of the lots' items come in colors.
    func canChangeColor(of ids: Set<BrickLink.Lot.ID>) -> Bool {
        document.inventory.lots.contains { ids.contains($0.id) && $0.reference.raw.sourceCatalog == nil && $0.item?.itemType?.hasColors != false }
    }
}

/// Replaces the item of the lots, keeping their colors where possible.
struct ChangeItemView: View {
    let model: InventoryViewModel
    let ids: Set<BrickLink.Lot.ID>
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var workspace
    @State private var browser = ItemBrowserModel()
    @State private var width: CGFloat = 0
    @State private var pendingItem: BrickLink.Item?
    @State private var color: BrickLink.Color?

    var body: some View {
        NavigationStack {
            ItemBrowser(model: browser, showsCategoryList: width >= 700) { change(to: $0) }
                .navigationTitle(ids.count == 1 ? "Change Item" : "Change Item of \(ids.count) Lots")
                .toolbarTitleDisplayMode(.inline)
                .navigationDestination(item: $pendingItem) { item in
                    ColorChooser(catalog: item.catalog, item: item, selection: $color) { apply(item, color: $0) }
                        .navigationTitle("Choose the Correct Color")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Change") { if let color { apply(item, color: color) } }.disabled(color == nil)
                            }
                        }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Change", systemImage: "checkmark", role: .confirm) { browser.selectedItem.map(change) }
                            .disabled(browser.selectedItem == nil)
                    }
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(minWidth: 360, idealWidth: 860, minHeight: 440, idealHeight: 640)
        .presentationSizing(.fitted)
        .task { await browser.start(workspace: workspace, showing: model.commonItem(of: ids)) }
    }

    private func change(to item: BrickLink.Item) {
        // Imported numbers may identify something entirely different in BrickLink. Correcting just
        // the design mustn't silently pair it with the catalog default or overwrite the raw IDs.
        if item.itemType?.hasColors == true,
           model.document.inventory.lots.contains(where: { ids.contains($0.id) && $0.reference.raw.sourceCatalog != nil }) {
            color = nil
            pendingItem = item
            return
        }
        model.apply(.set(values: [.item(to: item)], lots: ids))
        dismiss()
    }

    private func apply(_ item: BrickLink.Item, color: BrickLink.Color) {
        model.apply(.set(values: [.item(to: item), .color(to: .color(color))], lots: ids))
        dismiss()
    }
}

/// Sets the color of the lots; the colors their item is known in come first.
struct ChangeColorView: View {
    let model: InventoryViewModel
    let ids: Set<BrickLink.Lot.ID>
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var workspace
    @State private var color: BrickLink.Color?
    @State private var catalog: BrickLink.Catalog?

    var body: some View {
        NavigationStack {
            Group {
                if let catalog {
                    ColorChooser(catalog: catalog, item: model.commonItem(of: ids), selection: $color) { change(to: $0) }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(ids.count == 1 ? "Change Color" : "Change Color of \(ids.count) Lots")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change", systemImage: "checkmark", role: .confirm) { color.map(change) }
                        .disabled(color == nil)
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 380, minHeight: 420, idealHeight: 560)
        .task {
            color = model.commonColor(of: ids)
            catalog = await workspace.loadedCatalog()
        }
    }

    private func change(to color: BrickLink.Color) {
        // Colorless items keep "(Not Applicable)".
        let targets = Set(model.document.inventory.lots.filter {
            ids.contains($0.id) && $0.reference.raw.sourceCatalog == nil && $0.item?.itemType?.hasColors != false
        }.map(\.id))
        model.apply(.set(values: [.color(to: .color(color))], lots: targets))
        dismiss()
    }
}
