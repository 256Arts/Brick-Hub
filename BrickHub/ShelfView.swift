import BrickWorkspace
import SwiftUI

struct ShelfDestination: Hashable {
    let name: String
}

/// Only affects the shelf map. The list still gives access to all remarks.
struct ShelfDisplay: Codable {
    var paged = false
    var overrides: [String: Bool] = [:]
    /// Collections use the entire remarks field as an address, not a mixture of addresses and notes.
    var showAllByDefault = false
    private enum CodingKeys: CodingKey { case paged, overrides }

    func includes(_ name: String) -> Bool {
        if let choice = overrides[name] { return choice }
        if showAllByDefault { return !name.isEmpty }
        guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { return false }
        return name.contains(where: \.isNumber) || name.allSatisfy(\.isUppercase)
            || (name.count == 1 && name.first?.isLetter == true)
    }
}

struct ShelfSettings: View {
    let names: [String]
    @State var draft: BrickLink.ShelfLayout
    @State var display: ShelfDisplay
    let save: (BrickLink.ShelfLayout, ShelfDisplay) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let included = names.filter(display.includes)
        let addresses = included.map(draft.segments)
        let depth = addresses.map(\.count).max() ?? 0
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        ShelfNamePicker(names: names, layout: draft, display: $display)
                    } label: {
                        LabeledContent("Show on Shelves", value: "\(included.count) of \(names.count)")
                    }
                } footer: {
                    if display.showAllByDefault {
                        Text("All collection locations are shown by default. Hiding a location here keeps it in the list.")
                    } else {
                        Text("Names without spaces that contain a number, a single letter or all capital letters are shown by default. Review the list to include other locations or hide notes.")
                    }
                }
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
                if !included.isEmpty {
                    Section("Preview") {
                        ForEach(included.prefix(4), id: \.self) { name in
                            LabeledContent(name, value: draft.segments(of: name).joined(separator: "  ›  "))
                        }
                        Toggle("Page by First Segment", isOn: $display.paged)
                    }
                }
                ForEach((0..<depth).dropFirst(display.paged ? 1 : 0), id: \.self) { index in
                    ShelfLevelSettings(index: index, addresses: addresses, level: $draft[index])
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Shelf Layout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(draft, display); dismiss() } }
            }
        }
        .frame(idealWidth: 440, idealHeight: 580)
    }
}

private struct ShelfNamePicker: View {
    let names: [String]
    let layout: BrickLink.ShelfLayout
    @Binding var display: ShelfDisplay
    @State private var search = ""

    var body: some View {
        let matches = search.isEmpty ? names : names.filter { $0.localizedStandardContains(search) }
        let segments = LocationSegment.hierarchy(matches, named: \.self, layout: layout)
        List(segments) { segment in
            ShelfNameBranch(segment: segment, display: $display)
        }
        .searchable(text: $search)
        .navigationTitle("Show on Shelves")
    }
}

private struct ShelfNameBranch: View {
    let segment: LocationSegment<String>
    @Binding var display: ShelfDisplay

    var body: some View {
        if segment.children.isEmpty, segment.locations.count == 1, let name = segment.locations.first {
            toggle(name, title: segment.id)
        } else {
            DisclosureGroup(segment.id) {
                ForEach(segment.locations, id: \.self) { toggle($0, title: $0) }
                ForEach(segment.children) { ShelfNameBranch(segment: $0, display: $display) }
            }
        }
    }

    private func toggle(_ name: String, title: String) -> some View {
        Toggle(title, isOn: Binding {
            display.includes(name)
        } set: { display.overrides[name] = $0 })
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
    let paged: Bool
    @State private var selection = ""

    var body: some View {
        let addresses = locations.map { ShelfAddress(location: $0, parts: layout.segments(of: $0.name)) }
        let pages = paged ? Dictionary(grouping: addresses) { $0.parts[0] } : [:]
        let keys = pages.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let page = pages[selection] == nil ? keys.first : selection
        VStack(spacing: 0) {
            if let page, let index = keys.firstIndex(of: page) {
                HStack {
                    Button("Previous Shelf", systemImage: "chevron.backward") { selection = keys[index - 1] }
                        .disabled(index == 0)
                    Picker("Shelf", selection: Binding(get: { page }, set: { selection = $0 })) {
                        ForEach(keys, id: \.self) { Text($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    Button("Next Shelf", systemImage: "chevron.forward") { selection = keys[index + 1] }
                        .disabled(index == keys.count - 1)
                }
                .labelStyle(.iconOnly)
                .padding(.top)
            }
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 16) {
                    if let page, let group = pages[page] {
                        ShelfGroup(addresses: group, layout: layout, depth: 1)
                    } else if !addresses.isEmpty {
                        ShelfGrid(addresses: addresses, layout: layout, depth: 0)
                    } else if unplaced == nil {
                        ContentUnavailableView("No Shelves", systemImage: "square.grid.3x3",
                                               description: Text("Choose locations in Shelf Layout."))
                    }
                    if let unplaced { ShelfCell(location: unplaced) }
                }
                .padding()
            }
            .defaultScrollAnchor(.topLeading)
            .id(page)
        }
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
                        ShelfGroup(addresses: groups[key] ?? [], layout: layout, depth: depth + 1)
                    }
                }
            }
        }
    }
}

private struct ShelfGroup: View {
    let addresses: [ShelfAddress]
    let layout: BrickLink.ShelfLayout
    let depth: Int

    var body: some View {
        let children = addresses.filter { $0.parts.count > depth }
        let leaves = addresses.filter { $0.parts.count == depth }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(leaves, id: \.location.id) { ShelfCell(location: $0.location) }
            if !children.isEmpty {
                ShelfGrid(addresses: children, layout: layout, depth: depth)
            }
        }
    }
}

private struct ShelfCell: View {
    let location: StoreLocation

    var body: some View {
        let name = FilterToken.locationName(location.name)
        let previews = location.previews(limit: 4)
        let count = Text("^[\(location.lotCount) lot](inflect: true)")
        NavigationLink(value: ShelfDestination(name: location.name)) {
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(name).font(.subheadline.weight(.medium))
                    if let condition = location.conditionTitle {
                        Text(condition).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(location.lotCount, format: .number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                if !previews.isEmpty {
                    LotPreviewStack(lots: previews, size: 30)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(minWidth: 90, minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
            .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 8))
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .modifier(LocationDropTarget(destination: location.name))
        .accessibilityLabel(Text(name))
        .accessibilityValue(location.conditionTitle.map { Text("\(Text($0)), ^[\(location.lotCount) lot](inflect: true)") }
                            ?? count)
    }
}
