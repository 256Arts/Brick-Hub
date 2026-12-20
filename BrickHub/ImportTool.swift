import BrickWorkspace
import SwiftUI
import UniformTypeIdentifiers

/// CSV/TSV rows to map to lot fields, and where the lots go.
struct ImportRequest: Identifiable {
    enum Destination {
        /// Lots dropped or pasted onto an inventory's table.
        case inventory(InventoryViewModel)
        /// A spreadsheet opened with Open… or dropped on the window: a new library inventory.
        case newInventory(named: String)
        /// A provider file from the library. Never fall back to treating site statistics as stock.
        case newCollection
    }

    let id = UUID()
    var destination: Destination
    var text: String?
    var source: String?
}

/// Adds lots from a CSV/TSV file or pasted text, with a column mapping (`CsvImportDialog`).
struct ImportTool: View {
    let request: ImportRequest
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var source: LocalizedStringKey?
    @State private var delimiter = Character(",")
    @State private var firstRowIsHeader = true
    @State private var decimalComma = false
    @State private var itemType = Character("P")
    @State private var mapping: [BrickLink.CSV.Column] = []
    @State private var choosesFile = false
    @State private var isImporting = false
    @State private var provider: BrickLink.CollectionImport?
    @State private var useGenericMapping = false
    @State private var isChecking = false
    @State private var previewRevision = 0
    @State private var acceptsLooseStock = false
    @State private var locationColumn: Int?
    @State private var listColumn: Int?
    @State private var duplicateCount = 0
    @State private var fileName = String(localized: "My Collection")

    /// A preview of the first records, re-split when the separator changes.
    @State private var previewRows: [[String]] = []
    private var columnCount: Int { previewRows.map(\.count).max() ?? 0 }
    private var hasItemColumn: Bool { mapping.contains { $0 == .field(.itemID) || $0 == .elementID } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Choose File…", systemImage: "doc") { choosesFile = true }
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { load(pasted, from: "Pasted Text") }
                    }
                } footer: {
                    if let source { Text(source) } else if isCollectionRequest {
                        Text("Choose a Rebrickable Set List or Part List, or a Brickset export of your sets or minifigures. You can also paste CSV or tab-separated rows.")
                    } else { Text("Choose a CSV or tab-separated file, or paste rows copied from a spreadsheet.") }
                }

                if let provider {
                    CollectionPreview(preview: provider, header: previewRows.first ?? [], name: fileName,
                                      destination: collectionTarget?.document.title, duplicateCount: duplicateCount,
                                      locationColumn: $locationColumn, listColumn: $listColumn, acceptsLooseStock: $acceptsLooseStock)
                    if !isCollectionRequest, provider.supportsListColumn, provider.requiresLooseConfirmation {
                        // Part,Color,Quantity is also used by ordinary spreadsheets with BrickLink IDs.
                        Button("Not Rebrickable? Map as BrickLink Columns…") {
                            useGenericMapping = true
                            self.provider = nil
                            isChecking = false
                            previewRevision += 1
                        }
                    }
                } else if isChecking {
                    ProgressView("Checking collection…")
                } else if !text.isEmpty, isCollectionRequest {
                    Text("This export isn’t recognized. Check the provider and include the original header row.")
                } else if !text.isEmpty {
                    Section("Format") {
                        Picker("Separator", selection: $delimiter) {
                            Text("Comma").tag(Character(","))
                            Text("Semicolon").tag(Character(";"))
                            Text("Tab").tag(Character("\t"))
                        }
                        Toggle("First Row Is a Header", isOn: $firstRowIsHeader)
                        Picker("Decimal Separator", selection: $decimalComma) {
                            Text("Period (1.5)").tag(false)
                            Text("Comma (1,5)").tag(true)
                        }
                    }
                    Section {
                        if !mapping.contains(.field(.itemType)), let types = workspace.catalog.catalog?.itemTypes {
                            Picker("Item Type", selection: $itemType) {
                                ForEach(types) { Text($0.name).tag($0.id) }
                            }
                        }
                        ForEach(0 ..< columnCount, id: \.self) { column in
                            Picker(selection: fieldBinding(column)) {
                                ForEach(BrickLink.CSV.Column.choices, id: \.self) { Text($0.title) }
                            } label: {
                                Text(columnTitle(column))
                                Text(sample(column)).lineLimit(1)
                            }
                        }
                    } header: {
                        Text("Columns")
                    } footer: {
                        if !hasItemColumn { Text("Map a column to Item ID or LEGO Element ID to import rows.") }
                    }
                }
            }
            .disabled(isImporting)
            .formStyle(.grouped)
            .navigationTitle(navigationTitle)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }.disabled(isImporting) }
                ToolbarItem(placement: .confirmationAction) {
                    if isImporting {
                        ProgressView().controlSize(.small)
                    } else if let provider {
                        Button(collectionTarget == nil ? "Create" : "Import") { importCollection(provider) }
                            .disabled(isChecking || provider.lists.isEmpty || (provider.requiresLooseConfirmation && !acceptsLooseStock))
                    } else {
                        Button(isNewInventory ? "Create" : "Import") { runImport() }.disabled(isChecking || isCollectionRequest || !hasItemColumn)
                    }
                }
            }
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: isCollectionRequest ? [.commaSeparatedText, .tabSeparatedText, .plainText] : BrickLink.InventoryFileFormat.contentTypes) { result in
                switch result {
                case let .success(url): read(url)
                case let .failure(error): report(error.localizedDescription)
                }
            }
            .onChange(of: delimiter) { remap(); checkProvider() }
            .onChange(of: locationColumn) { checkProvider() }
            .onChange(of: listColumn) { checkProvider() }
            .task(id: previewRevision) {
                guard !text.isEmpty, !useGenericMapping else { return }
                let result = await BrickLink.CollectionImport.preview(text: text, delimiter: delimiter,
                                                                     catalog: await workspace.loadedCatalog(),
                                                                     locationColumn: locationColumn, listColumn: listColumn)
                guard !Task.isCancelled else { return }
                provider = result
                duplicateCount = result?.possibleDuplicates(in: collectionTarget?.document.inventory.lots ?? []) ?? 0
                isChecking = false
            }
            .onChange(of: firstRowIsHeader) { remap() }
            .onAppear {
                if case let .newInventory(name) = request.destination { fileName = name }
                if let text = request.text, self.text.isEmpty { load(text, from: "\(request.source ?? "")") }
            }
        }
        .interactiveDismissDisabled(isImporting)
    }

    private var isNewInventory: Bool {
        if case .inventory = request.destination { false } else { true }
    }

    private var isCollectionRequest: Bool {
        if case .newCollection = request.destination { true } else { false }
    }

    /// Never append personal data to a marketplace inventory or flatten multiple source lists.
    private var collectionTarget: InventoryViewModel? {
        guard case let .inventory(model) = request.destination, model.document.canChangePurpose,
              model.document.purpose == .collection, model.canEditLots, provider?.lists.count == 1 else { return nil }
        return model
    }

    private func checkProvider() {
        guard !useGenericMapping else { return }
        isChecking = !text.isEmpty
        previewRevision += 1
    }

    private var navigationTitle: LocalizedStringKey {
        if isCollectionRequest || provider != nil { return "Import Collection" }
        if case let .newInventory(name) = request.destination { return "Open “\(name)”" }
        return "Import Lots"
    }

    private func report(_ message: String) {
        switch request.destination {
        case let .inventory(model): model.editError = message
        case .newInventory, .newCollection: window.error = .init(title: "Couldn’t Open File", message: message)
        }
    }

    private func fieldBinding(_ column: Int) -> Binding<BrickLink.CSV.Column> {
        Binding { column < mapping.count ? mapping[column] : .ignore } set: { if column < mapping.count { mapping[column] = $0 } }
    }

    private func columnTitle(_ column: Int) -> String {
        if firstRowIsHeader, let header = previewRows.first, column < header.count, !header[column].isEmpty { return header[column] }
        return String(localized: "Column \(column + 1)")
    }

    private func sample(_ column: Int) -> String {
        previewRows.dropFirst(firstRowIsHeader ? 1 : 0).prefix(3).compactMap { column < $0.count ? $0[column] : nil }
            .joined(separator: ", ")
    }

    private func load(_ string: String, from description: LocalizedStringKey) {
        useGenericMapping = false
        provider = nil
        acceptsLooseStock = false
        locationColumn = nil
        listColumn = nil
        text = string
        source = description
        // Spreadsheets paste tab-separated; otherwise pick whichever separator splits the first line best.
        let line = string.drop(while: { $0.isNewline || $0 == "\u{FEFF}" }).prefix { !$0.isNewline }
        delimiter = [Character("\t"), Character(";"), Character(",")].max { a, b in
            line.filter { $0 == a }.count < line.filter { $0 == b }.count
        } ?? ","
        remap()
        checkProvider()
    }

    private func remap() {
        previewRows = BrickLink.CSV.records(in: text, delimiter: delimiter, limit: 200).rows
        let header = firstRowIsHeader ? previewRows.first ?? [] : []
        var guessed = BrickLink.CSV.columns(forHeader: header)
        guessed += Array(repeating: .ignore, count: max(0, columnCount - guessed.count))
        mapping = guessed
    }

    /// A spreadsheet loads for mapping; a `.bsx` or BrickLink XML file needs none and is added right away.
    private func read(_ url: URL) {
        if case let .inventory(model) = request.destination, BrickLink.InventoryFileFormat(url: url) != .delimitedText {
            Task { await model.importFiles([url], workspace: workspace, window: window) }
            dismiss()
            return
        }
        do {
            let contents = try url.scopedText()
            fileName = url.inventoryName
            load(contents, from: "\(url.lastPathComponent)")
        } catch {
            report(error.localizedDescription)
        }
    }

    private func importCollection(_ preview: BrickLink.CollectionImport) {
        let lists = preview.confirmedLists(acceptsLooseStock: acceptsLooseStock)
        guard !isImporting, !isChecking, let first = lists.first else { return }
        if let target = collectionTarget {
            if let result = target.apply(.add(lots: first.lots)) { target.selection = Set(result.insertedLots) }
            dismiss()
            return
        }
        isImporting = true
        Task {
            var created: [InventoryID] = []
            do {
                for list in lists {
                    let inventory = list.inventory(currencyCode: AppSettings.newInventoryCurrency)
                    created.append(try await workspace.saveToLibrary(inventory, named: list.libraryName(fallback: fileName)))
                }
            } catch {
                window.error = .init(title: "Couldn’t Import Collection",
                                     message: String(localized: "Created \(created.count) collections. \(error.localizedDescription)"))
            }
            if let first = created.first {
                window.selection = .inventory(first)
                window.compactColumn = .detail
            }
            isImporting = false
            dismiss()
        }
    }

    private func runImport() {
        guard !isChecking, provider == nil, !isCollectionRequest else { return }
        isImporting = true
        Task {
            defer { isImporting = false }
            let catalog = await workspace.loadedCatalog()
            var options = BrickLink.CSV.Options(defaultItemType: itemType)
            if decimalComma { options.locale = Locale(identifier: "de_DE") }
            let rows = BrickLink.CSV.records(in: text, delimiter: delimiter).rows.dropFirst(firstRowIsHeader ? 1 : 0)
            let (lots, report) = BrickLink.CSV.lots(from: rows, columns: mapping, options: options, catalog: catalog)
            guard !lots.isEmpty else {
                self.report(String(localized: "No rows could be imported. Check which columns hold item ids."))
                dismiss()
                return
            }
            switch request.destination {
            case .newCollection: return
            case let .inventory(model):
                if let result = model.apply(.add(lots: lots)) { model.selection = Set(result.insertedLots) }
                workspace.fillCatalogGaps(in: model.document)
            case let .newInventory(name):
                do {
                    let inventory = BrickLink.Inventory(lots: lots, currencyCode: AppSettings.newInventoryCurrency
                        ?? Locale.current.currency?.identifier ?? "USD")
                    window.selection = .inventory(try await workspace.saveToLibrary(inventory, named: name))
                } catch {
                    self.report(error.localizedDescription)
                }
            }
            if report.invalidLotCount > 0 {
                self.report(String(localized: "^[\(report.invalidLotCount) lot](inflect: true) couldn’t be matched to catalog items and were imported incomplete."))
            }
            dismiss()
        }
    }
}

extension InventoryViewModel {
    /// Files dropped onto the table: `.bsx` and BrickLink XML lots are added as one undo step each;
    /// a spreadsheet asks for its columns first.
    func importFiles(_ urls: [URL], workspace: Workspace, window: WindowModel) async {
        for url in urls {
            guard let format = BrickLink.InventoryFileFormat(url: url) else { continue }
            do {
                if format == .delimitedText {
                    window.importRequest = ImportRequest(destination: .inventory(self), text: try url.scopedText(),
                                                         source: url.lastPathComponent)
                } else {
                    let data = try url.scopedContents()
                    add(try BrickLink.importInventory(data, format: format, catalog: await workspace.loadedCatalog()), workspace: workspace)
                }
            } catch {
                editError = error.localizedDescription
            }
        }
    }

    /// Text pasted onto the table: BrickLink XML (or a `.bsx`) is added; spreadsheet rows ask for their columns.
    func importText(_ text: String, workspace: Workspace, window: WindowModel) async {
        let format = BrickLink.InventoryFileFormat(text: text)
        guard format != .delimitedText else {
            window.importRequest = ImportRequest(destination: .inventory(self), text: text, source: String(localized: "Pasted Text"))
            return
        }
        do {
            add(try BrickLink.importInventory(Data(text.utf8), format: format, catalog: await workspace.loadedCatalog()), workspace: workspace)
        } catch {
            editError = error.localizedDescription
        }
    }

    /// Adds imported lots, then fetches the items the catalog lacks (`Workspace.fillCatalogGaps(in:)`).
    private func add(_ imported: BrickLink.XMLImport, workspace: Workspace) {
        guard !imported.lots.isEmpty else { return }
        if let result = apply(.add(lots: imported.lots)) { selection = Set(result.insertedLots) }
        workspace.fillCatalogGaps(in: document)
        if imported.report.invalidLotCount > 0 {
            editError = String(localized: "^[\(imported.report.invalidLotCount) lot](inflect: true) couldn’t be matched to catalog items and were imported incomplete.")
        }
    }
}
