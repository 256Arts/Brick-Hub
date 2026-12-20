import BrickWorkspace
import SwiftUI

struct ShelfDestination: Hashable {
    let name: String
}

struct ShelfSettings: View {
    let names: [String]
    @State var draft: BrickLink.ShelfLayout
    let save: (BrickLink.ShelfLayout) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let addresses = names.map(draft.segments)
        let depth = addresses.map(\.count).max() ?? 0
        NavigationStack {
            Form {
                Section {
                    Toggle("Detect Separators", isOn: $draft.automatic)
                    if !draft.automatic {
                        TextField("Separator Characters", text: $draft.separators)
                            .autocorrectionDisabled()
                    }
                    Toggle("Split Letters and Numbers", isOn: $draft.splitLettersAndNumbers)
                } header: {
                    Text("Location Names")
                } footer: {
                    Text("Each separator starts a new segment. To keep 1.5 together in A-1.5, use only the hyphen as a separator.")
                }
                Section("Preview") {
                    ForEach(names.prefix(4), id: \.self) { name in
                        LabeledContent(name, value: draft.segments(of: name).joined(separator: "  ›  "))
                    }
                }
                ForEach(0..<depth, id: \.self) { index in
                    ShelfLevelSettings(index: index, addresses: addresses, level: $draft[index])
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Shelf Layout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(draft); dismiss() } }
            }
        }
        .frame(idealWidth: 440, idealHeight: 580)
    }
}

private struct ShelfLevelSettings: View {
    let index: Int
    let addresses: [[String]]
    @Binding var level: BrickLink.ShelfLayout.Level

    private var examples: String {
        var values: [String] = []
        for address in addresses where address.count > index && !values.contains(address[index]) {
            values.append(address[index])
            if values.count == 4 { break }
        }
        return values.joined(separator: ", ")
    }

    var body: some View {
        Section("Segment \(index + 1) · \(examples)") {
            Picker("Numbering", selection: $level.down) {
                Label("Right", systemImage: "arrow.right").tag(false)
                Label("Down", systemImage: "arrow.down").tag(true)
            }
            .pickerStyle(.segmented)
            Stepper(value: $level.wrap, in: 1...999) {
                if level.down {
                    Text("Wrap after ^[\(level.wrap) row](inflect: true)")
                } else {
                    Text("Wrap after ^[\(level.wrap) column](inflect: true)")
                }
            }
        }
    }
}

struct ShelfView: View {
    let locations: [StoreLocation]
    let unplaced: StoreLocation?
    let layout: BrickLink.ShelfLayout

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 16) {
                ShelfGrid(addresses: locations.map { ShelfAddress(location: $0, parts: layout.segments(of: $0.name)) },
                          layout: layout, depth: 0)
                if let unplaced { ShelfCell(location: unplaced) }
            }
            .padding()
        }
        .defaultScrollAnchor(.topLeading)
    }
}

private struct ShelfAddress {
    let location: StoreLocation
    let parts: [String]
}

/// Each segment lays out the groups inside one parent. A prefix can be a location itself,
/// and distinct names with identical parsed segments must still have separate links.
private struct ShelfGrid: View {
    let addresses: [ShelfAddress]
    let layout: BrickLink.ShelfLayout
    let depth: Int

    var body: some View {
        let groups = Dictionary(grouping: addresses) { $0.parts[depth] }
        let keys = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let rows = layout[depth].rows(keys)
        Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows, id: \.first) { row in
                GridRow {
                    ForEach(row, id: \.self) { key in
                        ShelfGroup(name: key, addresses: groups[key] ?? [], layout: layout, depth: depth + 1)
                    }
                }
            }
        }
    }
}

private struct ShelfGroup: View {
    let name: String
    let addresses: [ShelfAddress]
    let layout: BrickLink.ShelfLayout
    let depth: Int

    var body: some View {
        let children = addresses.filter { $0.parts.count > depth }
        let leaves = addresses.filter { $0.parts.count == depth }
        VStack(alignment: .leading, spacing: 6) {
            if !children.isEmpty { Text(name).font(.headline).foregroundStyle(.secondary) }
            ForEach(leaves, id: \.location.id) { ShelfCell(location: $0.location) }
            if !children.isEmpty {
                ShelfGrid(addresses: children, layout: layout, depth: depth)
            }
        }
        .padding(children.isEmpty ? 0 : 10)
        .background(.quaternary.opacity(children.isEmpty ? 0 : 0.5), in: .rect(cornerRadius: 14))
    }
}

private struct ShelfCell: View {
    let location: StoreLocation

    var body: some View {
        NavigationLink(value: ShelfDestination(name: location.name)) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 4) {
                    Text(FilterToken.locationName(location.name)).fontWeight(.medium)
                    LotPreviewStack(lots: Array(location.previews.prefix(4)))
                }
                Text(FilterToken.locationName(location.name)).fontWeight(.medium)
            }
            .frame(width: 104, height: 68)
            .padding(6)
            .background(.background, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(.separator) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue("^[\(location.lotCount) lot](inflect: true)")
    }
}
