import BrickWorkspace
import SwiftUI

struct CollectionCheckSheet: View {
    let build: InventoryDocument
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [InventoryID]?
    @State private var selection: InventoryID?
    @State private var check: BrickLink.CollectionCheck?
    @State private var failure: String?

    private struct Request: Equatable {
        let collection: InventoryID?
        let revision: Int
    }

    var body: some View {
        NavigationStack {
            Group {
                if let choices, !choices.isEmpty {
                    List {
                        Section {
                            Picker("Collection", selection: $selection) {
                                Text("Choose a Collection").tag(InventoryID?.none)
                                ForEach(choices, id: \.self) { id in
                                    Text(workspace.title(for: id) ?? id.description).tag(id)
                                }
                            }
                            .pickerStyle(.menu)
                        } footer: {
                            Text("Checks only loose parts and minifigures you still need. Parts inside sets don’t count. Neither inventory will change.")
                        }
                        if selection != nil {
                            CollectionCheckResults(check: check, failure: failure)
                        }
                    }
                    .task(id: Request(collection: selection, revision: build.revision)) {
                        check = nil
                        failure = nil
                        guard let selection else { return }
                        do {
                            let result = try await workspace.checkBuild(build.inventory.lots, against: selection)
                            if !Task.isCancelled { check = result }
                        } catch {
                            if !Task.isCancelled { failure = error.localizedDescription }
                        }
                    }
                } else if choices == nil {
                    ProgressView("Finding Collections…")
                } else {
                    ContentUnavailableView("No Local Collections", systemImage: InventoryPurpose.collection.systemImage,
                                           description: Text("Create or open a Collection inventory on this device, then check again."))
                }
            }
            .navigationTitle("Check Against Collection")
            .navigationSubtitle(build.title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 540, minHeight: 380, idealHeight: 600)
        .task {
            let collections = await workspace.localCollections()
            guard !Task.isCancelled else { return }
            choices = collections
            if collections.count == 1 { selection = collections.first }
        }
    }
}

private struct CollectionCheckResults: View {
    let check: BrickLink.CollectionCheck?
    let failure: String?

    var body: some View {
        if let check {
            CollectionCheckSummary(pickCount: check.pickCount, missingCount: check.missingCount)
            ForEach(check.locations) { location in
                Section {
                    ForEach(location.picks) { line in
                        CollectionCheckRow(line: line, isPick: true)
                    }
                } header: {
                    Label(FilterToken.locationName(location.name), systemImage: BrickLinkSection.locations.systemImage)
                        .textCase(nil)
                }
            }
            if !check.missing.isEmpty {
                Section("Missing") {
                    ForEach(check.missing) { line in
                        CollectionCheckRow(line: line, isPick: false)
                    }
                }
            }
        } else if let failure {
            ContentUnavailableView("Couldn’t Check Collection", systemImage: "exclamationmark.triangle",
                                   description: Text(failure))
        } else {
            ProgressView("Checking Collection…")
        }
    }
}

private struct CollectionCheckSummary: View {
    let pickCount: Int
    let missingCount: Int

    var body: some View {
        Section {
            if pickCount == 0, missingCount == 0 {
                Label("You already have everything for this build.", systemImage: "checkmark.circle")
            } else {
                LabeledContent("To Pick", value: pickCount, format: .number)
                LabeledContent("Missing", value: missingCount, format: .number)
            }
        }
    }
}

private struct CollectionCheckRow: View {
    let line: BrickLink.CollectionCheck.Line
    let isPick: Bool

    var body: some View {
        let lot = line.lot
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).font(.headline)
                HStack {
                    if !lot.itemName.isEmpty { Text(lot.itemID) }
                    if lot.colorChoice == .any {
                        Text("Any Color")
                    } else if !lot.colorName.isEmpty {
                        ColorLabel(lot: lot)
                    } else if lot.colorID != 0, lot.colorID != BrickLink.Color.invalidID {
                        Text("Color #\(lot.colorID, format: .number.grouping(.never))")
                    }
                }
                .foregroundStyle(.secondary)
                if isPick {
                    Text(lot.collectionCondition?.title ?? "Unknown Condition").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("×\(line.quantity)", comment: "Number of pieces to pick or still missing.")
                .font(.title3.bold()).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
