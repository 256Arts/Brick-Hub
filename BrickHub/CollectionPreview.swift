import BrickWorkspace
import SwiftUI

/// Provider-specific sections of the same preview used for opening, pasting and dropping spreadsheets.
struct CollectionPreview: View {
    let preview: BrickLink.CollectionImport
    let header: [String]
    let name: String
    let destination: String?
    let duplicateCount: Int
    @Binding var locationColumn: Int?
    @Binding var listColumn: Int?
    @Binding var acceptsLooseStock: Bool
    @Environment(Workspace.self) private var workspace

    var body: some View {
        Section(preview.title) {
            if let destination {
                LabeledContent("Add to", value: destination)
            } else {
                Text("Each list will become a new collection in your library.")
            }
            if preview.supportsListColumn {
                Picker("Separate Lists By", selection: $listColumn) {
                    Text("One List").tag(Int?.none)
                    SourceColumns(header: header)
                }
            }
            Picker("Location", selection: $locationColumn) {
                Text("No Location").tag(Int?.none)
                SourceColumns(header: header)
            }
        }
        if preview.requiresLooseConfirmation {
            Section {
                Label("These quantities may include items inside sets. Importing them as loose stock could count them twice.",
                      systemImage: "exclamationmark.triangle")
                Toggle("Import These Quantities as Loose Stock", isOn: $acceptsLooseStock)
            }
        }
        Section("Import Summary") {
            if preview.lists.isEmpty { Text("No owned lots to import.") }
            ForEach(preview.lists) { list in
                let title = list.libraryName(fallback: name)
                ImportListSummary(list: list, title: title, nameExists: destination == nil && workspace.library.items.contains {
                    $0.name.caseInsensitiveCompare(title) == .orderedSame
                })
            }
            if duplicateCount > 0 {
                Label("^[\(duplicateCount) lot](inflect: true) may duplicate other stock. These quantities will be added, not merged.",
                      systemImage: "exclamationmark.triangle")
            }
            ForEach(preview.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
            }
            if !preview.omittedFields.isEmpty {
                Text("Fields not carried over: \(preview.omittedFields.formatted()).")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Link("Catalog mappings from Rebrickable", destination: URL(string: "https://rebrickable.com/downloads/")!)
        }
    }
}

private struct SourceColumns: View {
    let header: [String]

    var body: some View {
        // Header names may repeat. A column's identity in a single, immutable input table is its position.
        ForEach(header.enumerated(), id: \.offset) { column, title in
            Text("\(column + 1). \(title)").tag(column)
        }
    }
}

private struct ImportListSummary: View {
    let list: BrickLink.CollectionImport.List
    let title: String
    let nameExists: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(title) { Text("^[\(list.lots.count) lot](inflect: true)") }
            if nameExists {
                Label("A collection with this name may already have been imported. A separate copy will be created.",
                      systemImage: "exclamationmark.triangle")
            }
            if !list.unmatched.isEmpty {
                NavigationLink {
                    List(list.unmatched) { lot in
                        LabeledContent(lot.importIdentifier) { Text(lot.quantity, format: .number) }
                    }
                    .navigationTitle("Unmatched Items")
                } label: {
                    Text("\(list.unmatched.count) unmatched · Keep for correction")
                }
            }
        }
    }
}
