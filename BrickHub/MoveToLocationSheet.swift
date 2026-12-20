import BrickWorkspace
import SwiftUI

/// Moving a whole selection or splitting one collection lot. The context menu may target a
/// different lot from the selection, so keep the exact targets shown when opening the sheet.
struct MoveToLocationSheet: View {
    struct Request: Identifiable {
        let id = UUID()
        let revision: Int
        let ids: Set<BrickLink.Lot.ID>
        let source: String?
        let locations: [String]
        let quantity: Int?

        init(model: InventoryViewModel, ids: Set<BrickLink.Lot.ID>) {
            revision = model.document.revision
            self.ids = ids
            source = model.sharedValue(\.collectionLocation, of: ids)
            let names = Set(model.document.inventory.lots.lazy.map(\.collectionLocation))
            locations = names.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            quantity = ids.count == 1 ? ids.first.flatMap { model.row(for: $0)?.lot.quantity } : nil
        }
    }

    let model: InventoryViewModel
    let request: Request
    @Environment(\.dismiss) private var dismiss
    @State private var destination: String?
    @State private var newName = ""
    @State private var quantity: Int?

    init(model: InventoryViewModel, request: Request) {
        self.model = model
        self.request = request
        _quantity = State(initialValue: request.quantity)
    }

    /// A nil choice means entering a name. Only the explicit No Location choice clears it.
    private var target: String { destination ?? newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canMove: Bool {
        guard model.document.revision == request.revision, model.canEditLots,
              destination != nil || !target.isEmpty, target != request.source else { return false }
        guard let available = request.quantity, available > 1 else { return true }
        return quantity.map { (1...available).contains($0) } ?? false
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.document.revision != request.revision {
                    Text("The collection changed. Close this sheet and select the lots again.")
                } else {
                    MoveSource(source: request.source, lotCount: request.ids.count, available: request.quantity, quantity: $quantity)
                    Section {
                        Picker("To", selection: $destination) {
                            Text("New Location").tag(nil as String?)
                            Text("No Location").tag("")
                            ForEach(request.locations, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                        if destination == nil {
                            TextField("Location Name", text: $newName)
                                .autocorrectionDisabled()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Move to Location")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        guard canMove else { return }
                        let amount = quantity == request.quantity ? nil : quantity
                        model.apply(.moveToLocation(lots: request.ids, to: target, quantity: amount))
                        dismiss()
                    }
                    .disabled(!canMove)
                }
            }
        }
        .presentationSizing(.form)
        .presentationDetents([.medium, .large])
    }
}

private struct MoveSource: View {
    let source: String?
    let lotCount: Int
    let available: Int?
    @Binding var quantity: Int?

    var body: some View {
        Section {
            LabeledContent("From") {
                if let source { Text(FilterToken.locationName(source)) }
                else { Text("Multiple Locations") }
            }
            if let available {
                if available > 1 {
                    LabeledContent("Quantity") {
                        TextField("Quantity", value: $quantity, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                    }
                } else {
                    LabeledContent("Quantity", value: available, format: .number)
                }
            } else {
                LabeledContent("Lots", value: lotCount, format: .number)
            }
        } footer: {
            if let available, available > 1 {
                Text("Move all \(available) items or enter a smaller quantity to split the lot.",
                     comment: "The number is the available quantity in the selected lot.")
            }
        }
    }
}
