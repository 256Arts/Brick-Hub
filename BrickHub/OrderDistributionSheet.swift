import BrickWorkspace
import SwiftUI

/// Choose destinations explicitly: opening every inventory would also download unrelated iCloud files.
struct OrderDistributionSheet: View {
    let orderID: String
    let lots: [BrickLink.Lot]
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [InventorySummary] = []
    @State private var selection: Set<String> = []
    @State private var loading = true
    @State private var previewRequest: [InventoryID]?
    @State private var preview: DistributionPreview?
    @State private var applied = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let preview {
                    DistributionSections(preview: preview, applied: applied)
                } else if loading || previewRequest != nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else if targets.isEmpty {
                    ContentUnavailableView("No Builds or Wanted Lists", systemImage: "hammer",
                                           description: Text("Create an inventory with the Build purpose for each set you’re rebuilding."))
                } else {
                    Section {
                        ForEach(targets) { target in
                            Toggle(isOn: Binding { selection.contains(target.id) } set: { selected in
                                if selected { selection.insert(target.id) } else { selection.remove(target.id) }
                            }) {
                                Label(target.title, systemImage: target.kind == .brickLink ? "heart" : "hammer")
                            }
                        }
                    } header: {
                        Text("Choose Builds and Wanted Lists")
                    } footer: {
                        Text("Choose one inventory per set. Only Build inventories and local copies of wanted lists can receive parts. Nothing is uploaded to BrickLink.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Put Away Parts")
            .navigationSubtitle("Order #\(orderID)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if applied {
                        Button("Undo") { changeCounts(undo: true) }
                    } else if preview != nil {
                        Button("Back") { preview = nil }
                    } else {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if applied {
                        Button("Done") { dismiss() }
                    } else if let preview {
                        Button("Put Away") { changeCounts(undo: false) }.disabled(preview.sections.isEmpty)
                    } else {
                        Button("Preview") {
                            previewRequest = targets.filter { selection.contains($0.id) }.compactMap(\.inventoryID)
                        }
                        .disabled(selection.isEmpty || previewRequest != nil)
                    }
                }
            }
            .alert("Couldn’t Put Away Parts", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .frame(minWidth: 340, idealWidth: 580, minHeight: 420, idealHeight: 600)
        .task { await loadTargets() }
        .task(id: previewRequest) {
            guard let ids = previewRequest else { return }
            defer { previewRequest = nil }
            do {
                var documents: [InventoryDocument] = []
                for id in ids {
                    let document = try await WorkspaceActions(workspace: workspace).document(id)
                    try Task.checkCancellation()
                    guard document.purpose == .build else {
                        error = String(localized: "\(document.title) isn’t a Build inventory. Deselect it or change its purpose to Build.")
                        return
                    }
                    documents.append(document)
                }
                preview = DistributionPreview(order: lots, documents: documents)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func loadTargets() async {
        defer { loading = false }
        var choices = await WorkspaceActions(workspace: workspace).listInventories().filter { summary in
            if case .brickLink(.wantedList) = summary.inventoryID { return true }
            return summary.kind != .brickLink && (summary.purpose == nil || summary.purpose == BrickLink.InventoryPurpose.build.rawValue)
        }
        if workspace.account.features.contains(.wantedLists) {
            let account = workspace.account
            if account.wantedLists.value == nil {
                do { _ = try await account.updateWantedLists() }
                catch { self.error = error.localizedDescription }
            }
            let known = Set(choices.map(\.id))
            for list in account.wantedLists.value ?? [] {
                let id = InventoryID.brickLink(.wantedList(list.id))
                if !known.contains(id.description) { choices.append(InventorySummary(id: id, title: list.title)) }
            }
        }
        targets = choices.sorted { $0.title == $1.title ? $0.id < $1.id : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func changeCounts(undo: Bool) {
        guard let preview else { return }
        guard preview.documents.allSatisfy({ workspace.openDocument(for: $0.id) === $0 }) else {
            error = String(localized: "A target inventory closed. Preview the changes again.")
            return
        }
        do {
            if undo { try preview.distribution.undo() } else { try preview.distribution.apply() }
            applied = !undo
        } catch { self.error = error.localizedDescription }
    }
}

struct DistributionPreview {
    struct Group: Identifiable {
        let id: InventoryID
        let title: String
        let parts: [BrickLink.Lot]
    }

    let distribution: BuildDistribution
    let documents: [InventoryDocument]
    let sections: [Group]
    let leftovers: [BrickLink.Lot]

    init(order: [BrickLink.Lot], documents: [InventoryDocument]) {
        self.documents = documents
        let distribution = BuildDistribution(order: order, documents: documents)
        self.distribution = distribution
        leftovers = distribution.plan.leftovers
        let byBuild = Dictionary(grouping: distribution.plan.allocations, by: \.buildIndex)
        sections = documents.enumerated().compactMap { index, document in
            guard let allocations = byBuild[index] else { return nil }
            // A single order lot can fill multiple rows of the same set.
            let byLot = Dictionary(grouping: allocations, by: \.orderIndex)
            let parts = byLot.keys.sorted().map { position in
                var lot = order[position]
                lot.quantity = byLot[position, default: []].reduce(0) { $0 + $1.quantity }
                return lot
            }
            return Group(id: document.id, title: document.title, parts: parts)
        }
    }
}

private struct DistributionSections: View {
    let preview: DistributionPreview
    let applied: Bool

    var body: some View {
        if applied {
            Label("Have counts updated locally", systemImage: "checkmark.circle.fill")
        } else if preview.sections.isEmpty {
            Text("None of these parts are missing from the selected builds.")
        } else {
            Text("Builds closest to completion get parts first. Putting away parts updates Have counts in your inventories, not on BrickLink.")
        }
        ForEach(preview.sections) { group in
            Section { DistributionRows(parts: group.parts) } header: { Text(group.title) }
        }
        Section("Leftovers") {
            if preview.leftovers.isEmpty { Text("None").foregroundStyle(.secondary) }
            else { DistributionRows(parts: preview.leftovers) }
        }
    }
}

private struct DistributionRows: View {
    let parts: [BrickLink.Lot]

    var body: some View {
        ForEach(parts) { lot in
            HStack(spacing: 12) {
                LotPicture(item: lot.item, color: lot.color).frame(width: 76, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).font(.headline)
                    Text("\(Text(lot.condition.title)) · \(lot.colorName) · \(lot.itemID)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text("×\(lot.quantity)").font(.title3.bold()).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    }
}
