import BrickWorkspace
import SwiftUI

/// A row of picker menus above the lot table: item type, condition, color, category, locations.
/// Each picks one value of its field among the inventory's lots; the choice is a filter token
/// in the search field (clear it there or choose Any).
struct LotFilterBar: View {
    @Bindable var model: InventoryViewModel
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @AppStorage(AppSettings.shelfLayout) private var layoutData = Data()
    @AppStorage(AppSettings.collectionShelfLayout) private var collectionLayoutData = Data()
    @State private var values: [LotField: [Option]] = [:]

    nonisolated static let fields: [LotField] = [.itemType, .category, .condition, .color, .remarks]
    var body: some View {
        HStack(spacing: 8) {
            // Dropped when the pickers need the room.
            ViewThatFits(in: .horizontal) {
                Text("Filters:")
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            ForEach(Self.fields, id: \.self) { field in
                let options = values[field] ?? []
                // Hide pickers with nothing to choose, unless one of its values is applied. A view fixed to one
                // location (Locations) has no Location picker.
                if options.count > 1 || selection(field).wrappedValue != nil, field != .remarks || model.location == nil {
                    if field == .remarks {
                        LocationFilterPicker(options: options, layoutData: model.document.purpose == .collection ? collectionLayoutData : layoutData,
                                             selection: selection(field))
                    } else {
                        picker(field, options: options)
                    }
                }
            }
            if model.hasFill { fillPicker }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .task(id: [model.document.revision.description, separator]) {
            values = await Self.values(in: model.document.inventory, separator: separator)
        }
        .accessibilityIdentifier("LotFilterBar")
    }

    private var fillPicker: some View {
        Picker("Fill", selection: $model.fill) {
            Text("Fill").tag(InventoryViewModel.Fill?.none)
            Divider()
            ForEach(InventoryViewModel.Fill.allCases) { fill in
                Text(fill.title).tag(InventoryViewModel.Fill?.some(fill))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    private func picker(_ field: LotField, options: [Option]) -> some View {
        Picker(field.title, selection: selection(field)) {
            Text(field.title).tag(String?.none)
            Divider()
            ForEach(options) { option in
                Text("\(option.value) (\(option.count))")
                    .tag(String?.some(option.value))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    /// The value of this field's token, if any; setting replaces it. Locations are tokens of their own kind: they
    /// match one of a lot's `locations`, not text.
    private func selection(_ field: LotField) -> Binding<String?> {
        if field == .remarks {
            return Binding {
                model.tokens.first { $0.location != nil }?.location
            } set: { value in
                model.tokens.removeAll { $0.location != nil }
                if let value { model.tokens.append(FilterToken(location: value)) }
            }
        }
        return Binding {
            model.tokens.first { $0.filter.field == field && $0.filter.relation == .equals }?.filter.value
        } set: { value in
            model.tokens.removeAll { $0.filter.field == field && $0.filter.relation == .equals }
            if let value {
                model.tokens.append(FilterToken(filter: BrickLink.Filter(field: field, relation: .equals, value: value)))
            }
        }
    }

    struct Option: Identifiable, Sendable {
        let value: String
        let count: Int
        var id: String { value }
    }

    @concurrent
    private static func values(in inventory: BrickLink.Inventory, separator: String) async -> [LotField: [Option]] {
        let rows = inventory.rows(matching: [])
        let purpose = inventory.purpose
        var result: [LotField: [Option]] = [:]
        for field in fields {
            var counts: [String: Int] = [:]
            for row in rows {
                if field == .remarks {
                    let locations = row.lot.locations(for: purpose, separator: separator)
                    // "" is No Location: lots with empty remarks.
                    for location in locations.isEmpty ? [""] : locations { counts[location, default: 0] += 1 }
                } else {
                    let text = field.displayText(row)
                    if !text.isEmpty { counts[text, default: 0] += 1 }
                }
            }
            // No Location ("") last.
            result[field] = counts.sorted { $0.key.isEmpty != $1.key.isEmpty ? !$0.key.isEmpty
                : $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map { Option(value: $0.key, count: $0.value) }
        }
        return result
    }
}

private struct LocationFilterPicker: View {
    let options: [LotFilterBar.Option]
    let layoutData: Data
    @Binding var selection: String?

    var body: some View {
        let layout = (try? JSONDecoder().decode(BrickLink.ShelfLayout.self, from: layoutData)) ?? .init()
        let segments = LocationSegment.hierarchy(options.filter { !$0.value.isEmpty }, named: \.value, layout: layout)
        Menu {
            Button {
                selection = nil
            } label: {
                if selection == nil { Label("Any Location", systemImage: "checkmark") }
                else { Text("Any Location") }
            }
            Divider()
            ForEach(segments) { LocationFilterBranch(segment: $0, selection: $selection) }
            if let unplaced = options.first(where: { $0.value.isEmpty }) {
                LocationFilterChoice(option: unplaced, title: FilterToken.locationName(""), selection: $selection)
            }
        } label: {
            if let selection { Text(FilterToken.locationName(selection)) }
            else { Text("Location") }
        }
        .menuOrder(.fixed)
        .fixedSize()
    }
}

private struct LocationFilterBranch: View {
    let segment: LocationSegment<LotFilterBar.Option>
    @Binding var selection: String?

    var body: some View {
        if segment.children.isEmpty, segment.locations.count == 1, let location = segment.locations.first {
            LocationFilterChoice(option: location, title: segment.id, selection: $selection)
        } else {
            Menu(segment.id) {
                ForEach(segment.locations) { LocationFilterChoice(option: $0, title: $0.value, selection: $selection) }
                ForEach(segment.children) { LocationFilterBranch(segment: $0, selection: $selection) }
            }
            .menuOrder(.fixed)
        }
    }
}

private struct LocationFilterChoice: View {
    let option: LotFilterBar.Option
    let title: String
    @Binding var selection: String?

    var body: some View {
        Button {
            selection = option.value
        } label: {
            if selection == option.value {
                Label("\(title) (\(option.count))", systemImage: "checkmark")
            } else {
                Text("\(title) (\(option.count))")
            }
        }
    }
}
