import BrickWorkspace
import SwiftUI

struct BrickOwlCollectionSheet: View {
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window: WindowModel?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var tables: [BrickOwlTable] = []
    @State private var tableID: UUID?
    @State private var mapping = BrickOwlTable.Mapping()
    @State private var preview: BrickOwlPreview?
    @State private var selected: Set<UUID> = []
    @State private var preparing = false
    @State private var saving = false
    @State private var failure: String?

    private var table: BrickOwlTable? { tables.first { $0.id == tableID } }

    var body: some View {
        NavigationStack {
            Form {
                if let preview {
                    OwlSelection(preview: preview, selected: $selected)
                } else {
                    OwlAccount(connection: workspace.brickOwl, tables: $tables, tableID: $tableID, failure: $failure)
                    if tables.count > 1 {
                        Picker("Table", selection: $tableID) {
                            Text("Choose a Table").tag(nil as UUID?)
                            ForEach(tables) { table in Text("\(table.name) (\(table.count))").tag(table.id) }
                        }
                    }
                    if let table, table.count == 0 {
                        Text("No rows in this table.")
                    } else if let table {
                        OwlColumns(columns: table.columns, mapping: $mapping)
                    }
                    if preparing { ProgressView("Matching Items…") }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Section {
                    Link("Collection from Brick Owl", destination: URL(string: "https://www.brickowl.com/collection")!)
                    Link("Item and Color Mapping by Rebrickable", destination: URL(string: "https://rebrickable.com/downloads/")!)
                }
            }
            .formStyle(.grouped)
            .disabled(preparing || saving)
            .navigationTitle("Brick Owl Collection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if preview != nil {
                        Button("Back") { clearPreview() }.disabled(saving)
                    } else {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let preview {
                        Button("Save Copy") { save(preview) }.disabled(saving || selected.isEmpty)
                    } else if table != nil {
                        Button("Preview") { preparing = true }
                            .disabled(!mapping.isComplete || preparing || workspace.brickOwl.isRefreshing)
                    }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 540, minHeight: 420, idealHeight: 620)
        .interactiveDismissDisabled(saving)
        .onChange(of: workspace.brickOwl.revision) {
            tables = []
            tableID = nil
            clearPreview()
            if workspace.brickOwl.isConnected { failure = String(localized: "Couldn’t remove the key from Keychain. Try disconnecting again.") }
        }
        .onChange(of: tableID) { mapping = .init() }
        .task(id: preparing) {
            guard preparing, let table else { return }
            defer { preparing = false }
            do {
                let result = try await table.preview(mapping, catalog: await workspace.loadedCatalog())
                try Task.checkCancellation()
                failure = nil
                preview = result
                selected = Set(result.lots.map(\.id))
            } catch {
                if !Task.isCancelled { failure = owlMessage(error) }
            }
        }
    }

    private func clearPreview() {
        preparing = false
        preview = nil
        selected = []
        failure = nil
    }

    private func save(_ preview: BrickOwlPreview) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let currency = AppSettings.newInventoryCurrency ?? locale.currency?.identifier ?? "USD"
                let inventory = try preview.localCopy(selected: selected, currencyCode: currency)
                let id = try await workspace.saveToLibrary(inventory, named: String(localized: "Brick Owl Collection"))
                if let window {
                    window.selection = .inventory(id)
                    window.compactColumn = .detail
                } else { workspace.requestedInventory = id }
                dismiss()
            } catch {
                failure = String(localized: "Couldn’t save the copy to your library. Try again.")
            }
        }
    }
}

private struct OwlAccount: View {
    let connection: BrickOwlConnection
    @Binding var tables: [BrickOwlTable]
    @Binding var tableID: UUID?
    @Binding var failure: String?
    @State private var key = ""
    @State private var requested = false

    var body: some View {
        Section {
            if connection.isConnected {
                Button("Refresh") { requested = true }
                Button("Disconnect", role: .destructive) {
                    do { try connection.disconnect() } catch { failure = owlMessage(error) }
                }
            } else {
                Link("Create a Brick Owl API Key", destination: URL(string: "https://www.brickowl.com/user/api_keys")!)
                SecureField("Collection API Key", text: $key).privacySensitive()
                Button("Connect") { requested = true }.disabled(key.isEmpty)
            }
            if requested { ProgressView("Reading Collection…") }
        } header: {
            Text("Read Only")
        } footer: {
            if connection.isConnected {
                Text("Refresh reads your collection without changing saved copies. Disconnect removes the key from this device, not your copies.")
            } else {
                Text("Use a dedicated key with collection access only, never your password. The key stays in this device’s Keychain. Nothing from your library is sent to Brick Owl.")
            }
        }
        .disabled(connection.isRefreshing || requested)
        .task {
            do { try connection.checkConnection() } catch { failure = owlMessage(error) }
        }
        .task(id: requested) {
            guard requested else { return }
            defer { requested = false }
            let offered = connection.isConnected ? nil : key.trimmingCharacters(in: .whitespacesAndNewlines)
            key = ""
            failure = nil
            do {
                let updated = try await connection.refresh(connectingWith: offered)
                tables = updated
                tableID = updated.count == 1 ? updated.first?.id : nil
            } catch {
                if !Task.isCancelled { failure = owlMessage(error) }
            }
        }
    }
}

private struct OwlColumns: View {
    let columns: [String]
    @Binding var mapping: BrickOwlTable.Mapping

    var body: some View {
        Section {
            OwlField(title: "Brick Owl ID (BOID)", columns: columns, field: $mapping.boid)
            OwlField(title: "Quantity", columns: columns, field: $mapping.quantity)
            OwlField(title: "Brick Owl Color ID", columns: columns, field: $mapping.color, optional: true)
            OwlField(title: "Condition Code", columns: columns, field: $mapping.condition, optional: true)
        } header: {
            Text("Match Fields")
        } footer: {
            Text("Brick Owl doesn’t document the response fields. Choose a different column for each value. Use the item’s BOID, not the lot ID. Leave color blank if it’s already part of the BOID. Unrecognized conditions stay unspecified.")
        }
    }
}

private struct OwlField: View {
    let title: LocalizedStringKey
    let columns: [String]
    @Binding var field: String?
    var optional = false

    var body: some View {
        Picker(title, selection: $field) {
            if optional { Text("None").tag(nil as String?) } else { Text("Choose a Field").tag(nil as String?) }
            ForEach(columns, id: \.self) { column in Text(column).tag(column) }
        }
    }
}

private struct OwlSelection: View {
    let preview: BrickOwlPreview
    @Binding var selected: Set<UUID>

    var body: some View {
        Section {
            if selected.count == preview.lots.count {
                Button("Deselect All") { selected = [] }
            } else {
                Button("Select All") { selected = Set(preview.lots.map(\.id)) }
            }
        } header: {
            Text("\(selected.count) of \(preview.lots.count) Selected")
        } footer: {
            Text("Save a new, independent collection in your library. Unmatched items keep their Brick Owl IDs. Notes, locations and prices aren’t copied.")
            if preview.possibleDuplicates > 0 {
                Text("Possible duplicates: \(preview.possibleDuplicates). Each selected row stays separate.")
            }
        }
        Section {
            ForEach(preview.lots) { lot in
                Toggle(isOn: $selected[includesLot: lot.id]) {
                    VStack(alignment: .leading) {
                        Text("\(lot.quantity) × \(lot.itemID) \(lot.itemName)")
                        if lot.isIncomplete { Text("Unmatched").foregroundStyle(.orange) }
                        if !lot.colorName.isEmpty { Text(lot.colorName).foregroundStyle(.secondary) }
                        switch lot.collectionCondition {
                        case .new: Text("New")
                        case .used: Text("Used")
                        default: Text("Condition Unspecified")
                        }
                    }
                }
            }
        }
    }
}

private extension Set where Element == UUID {
    subscript(includesLot id: UUID) -> Bool {
        get { contains(id) }
        set { if newValue { insert(id) } else { remove(id) } }
    }
}

private func owlMessage(_ error: any Error) -> String {
    switch error as? BrickOwlClient.Failure {
    case .accessDenied: String(localized: "Check the API key and its collection access. Disconnect to change a saved key.")
    case .throttled: String(localized: "Too many requests. Wait before refreshing again.")
    case .unsupportedResponse: String(localized: "Unsupported collection format. Expected a JSON array of records or named arrays with at least two scalar fields.")
    case .tooLarge: String(localized: "The collection is too large to preview safely.")
    case .invalidMapping: String(localized: "Choose different fields for the BOID, quantity and any optional values.")
    case .invalidRow(let number): String(localized: "Check your field choices. Row \(number) needs a numeric BOID, a positive whole quantity and a numeric color ID if supplied.")
    case .unavailable: String(localized: "Couldn’t refresh the collection. Check your connection and try again.")
    case nil: String(localized: "Couldn’t access the Brick Owl key in Keychain.")
    }
}
