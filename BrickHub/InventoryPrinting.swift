import BrickWorkspace
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The built-in layouts, replacing the desktop app's QML print scripts.
enum PrintTemplate: String, CaseIterable, Identifiable {
    /// Picture, quantity, item, color, condition, price and total (the "classic" script).
    case classicList
    /// Lots sorted by location with a checkbox, for collecting them (the "picklist" script).
    case pickList
    case drawerLabels

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .classicList: "Classic List"
        case .pickList: "Pick List"
        case .drawerLabels: "Drawer Labels"
        }
    }

    var rowHeight: CGFloat { self == .classicList ? 46 : 40 }
}

enum PaperSize: String, CaseIterable, Identifiable {
    case letter, a4

    var id: Self { self }
    var title: LocalizedStringKey { self == .letter ? "US Letter" : "A4" }
    /// Points.
    var size: CGSize { self == .letter ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842) }

    static var `default`: PaperSize {
        switch Locale.current.region {
        case .unitedStates, .canada, .mexico: .letter
        default: .a4
        }
    }
}

/// Everything a printed inventory needs, with pictures already loaded (`ImageRenderer` can't wait).
struct PrintJob {
    var title: String
    var date = Date()
    var currencyCode: String
    var template: PrintTemplate
    var paper: PaperSize
    var lots: [BrickLink.Lot]
    var pictures: [BrickLink.Picture.Key: CGImage] = [:]
    var labelStyle: PartArt.Style = .monochrome
    var labelPictures: [String: CGImage] = [:]

    static let margin: CGFloat = 40
    private static let firstHeaderHeight: CGFloat = 70
    private static let columnHeaderHeight: CGFloat = 22
    private static let footerHeight: CGFloat = 28
    private static let summaryHeight: CGFloat = 56

    /// The lots in print order.
    var orderedLots: [BrickLink.Lot] {
        switch template {
        case .classicList: return lots
        case .pickList: return lots.sortedForPicking()
        case .drawerLabels:
            var seen = Set<String>()
            return lots.filter {
                $0.itemTypeID == "P" && !$0.itemID.isEmpty && $0.status != .exclude && seen.insert($0.itemID).inserted
            }
        }
    }

    /// Lots per page, as the pages are laid out.
    var pages: [[BrickLink.Lot]] {
        let lots = orderedLots
        if template == .drawerLabels {
            let capacity = DrawerLabelLayout(paper: paper).capacity
            return stride(from: 0, to: lots.count, by: capacity).map { Array(lots[$0...].prefix(capacity)) }
        }
        let usable = paper.size.height - 2 * Self.margin - Self.footerHeight - Self.columnHeaderHeight
        let rowHeight = template.rowHeight
        let first = max(1, Int((usable - Self.firstHeaderHeight) / rowHeight))
        let other = max(1, Int(usable / rowHeight))
        var pages: [[BrickLink.Lot]] = []
        var index = 0
        while index < lots.count || pages.isEmpty {
            let count = pages.isEmpty ? first : other
            pages.append(Array(lots[index ..< min(lots.count, index + count)]))
            index += count
        }
        // The totals go under the last row; if they don't fit, they get a page of their own.
        if template == .classicList, let last = pages.last {
            let used = CGFloat(last.count) * rowHeight + (pages.count == 1 ? Self.firstHeaderHeight : 0)
            if used + Self.summaryHeight > usable { pages.append([]) }
        }
        return pages
    }

    func image(for lot: BrickLink.Lot) -> CGImage? {
        lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) }.flatMap { pictures[$0] }
    }

    /// Loads the cached pictures of the lots (downloading ones that are missing would stall printing).
    @MainActor
    mutating func loadPictures(from cache: BrickLink.PictureCache) async {
        if template == .drawerLabels {
            labelPictures = await DrawerLabelLayout.pictures(ids: orderedLots.map(\.itemID), style: labelStyle)
        } else {
            pictures = await LotPictures.cached(for: lots, from: cache)
        }
    }

    // MARK: Output

    @MainActor
    func pageImage(_ index: Int, scale: CGFloat = 2) -> CGImage? {
        let pages = self.pages
        guard pages.indices.contains(index) else { return nil }
        let renderer = ImageRenderer(content: PrintPage(job: self, index: index, lots: pages[index], pageCount: pages.count))
        renderer.scale = scale
        return renderer.cgImage
    }

    /// One PDF page per laid-out page, vector text.
    @MainActor
    func pdfData() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: paper.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let pages = self.pages
        for (index, lots) in pages.enumerated() {
            let renderer = ImageRenderer(content: PrintPage(job: self, index: index, lots: lots, pageCount: pages.count))
            renderer.proposedSize = .init(paper.size)
            renderer.render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }
}

/// Lot pictures for `ImageRenderer`, which can't wait for them to load.
enum LotPictures {
    static func keys(for lots: [BrickLink.Lot]) -> Set<BrickLink.Picture.Key> {
        Set(lots.compactMap { lot in lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) } })
    }

    static func cached(for lots: [BrickLink.Lot], from cache: BrickLink.PictureCache) async -> [BrickLink.Picture.Key: CGImage] {
        var pictures: [BrickLink.Picture.Key: CGImage] = [:]
        for key in keys(for: lots) {
            guard !Task.isCancelled else { break }
            if let image = await cache.cachedPicture(for: key)?.makeImage() { pictures[key] = image }
        }
        return pictures
    }

    /// Reports the cached pictures at once, then each missing one as it downloads (six at a time).
    @MainActor
    static func load(for lots: [BrickLink.Lot], from cache: BrickLink.PictureCache,
                     update: @MainActor (BrickLink.Picture.Key, CGImage) -> Void) async {
        let cached = await cached(for: lots, from: cache)
        guard !Task.isCancelled else { return }
        for (key, image) in cached { update(key, image) }
        var pending = Array(keys(for: lots).subtracting(cached.keys))
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: (BrickLink.Picture.Key, CGImage?).self) { group in
            func next() {
                guard let key = pending.popLast() else { return }
                group.addTask { (key, try? await cache.picture(for: key).makeImage()) }
            }
            for _ in 0 ..< 6 { next() }
            for await (key, image) in group {
                guard !Task.isCancelled else { return }
                if let image { update(key, image) }
                next()
            }
        }
    }
}

extension [BrickLink.Lot] {
    /// By location (remarks), lots without one last; the order for collecting an order's lots.
    func sortedForPicking() -> [BrickLink.Lot] {
        sorted { a, b in
            switch (a.remarks.isEmpty, b.remarks.isEmpty) {
            case (false, true): return true
            case (true, false): return false
            default:
                let order = a.remarks.localizedStandardCompare(b.remarks)
                return order == .orderedSame ? a.itemID.localizedStandardCompare(b.itemID) == .orderedAscending
                    : order == .orderedAscending
            }
        }
    }
}

// MARK: Pages

private struct PrintPage: View {
    let job: PrintJob
    let index: Int
    let lots: [BrickLink.Lot]
    let pageCount: Int

    var body: some View {
        if job.template == .drawerLabels {
            DrawerLabelPage(paper: job.paper, lots: lots, pictures: job.labelPictures, style: job.labelStyle)
        } else {
            listPage
        }
    }

    private var listPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            if index == 0 { header }
            columnHeader
            ForEach(lots) { lot in
                Group {
                    switch job.template {
                    case .classicList: ClassicRow(lot: lot, image: job.image(for: lot), currencyCode: job.currencyCode)
                    case .pickList: PickRow(lot: lot, image: job.image(for: lot))
                    case .drawerLabels: EmptyView()
                    }
                }
                .frame(height: job.template.rowHeight)
                Divider()
            }
            if job.template == .classicList, index == pageCount - 1 { summary }
            Spacer(minLength: 0)
            footer
        }
        .padding(PrintJob.margin)
        .frame(width: job.paper.size.width, height: job.paper.size.height, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, .light)
        .font(.system(size: 9))
        .foregroundStyle(.black)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.title).font(.system(size: 20, weight: .bold))
            Text(job.date, format: .dateTime.day().month(.wide).year())
                .foregroundStyle(.secondary)
        }
        .frame(height: 70, alignment: .topLeading)
    }

    @ViewBuilder
    private var columnHeader: some View {
        Group {
            switch job.template {
            case .classicList:
                HStack(spacing: 8) {
                    Color.clear.frame(width: 48)
                    Text("Qty").frame(width: 36, alignment: .trailing)
                    Text("Item").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Color").frame(width: 110, alignment: .leading)
                    Text("Cond.").frame(width: 34, alignment: .leading)
                    Text("Price").frame(width: 52, alignment: .trailing)
                    Text("Total").frame(width: 58, alignment: .trailing)
                }
            case .pickList:
                HStack(spacing: 8) {
                    Color.clear.frame(width: 16)
                    Text("Location").frame(width: 90, alignment: .leading)
                    Text("Qty").frame(width: 36, alignment: .trailing)
                    Color.clear.frame(width: 48)
                    Text("Item").frame(maxWidth: .infinity, alignment: .leading)
                }
            case .drawerLabels: EmptyView()
            }
        }
        .font(.system(size: 8, weight: .semibold))
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
        .frame(height: 22, alignment: .bottom)
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var summary: some View {
        let all = job.lots
        let items = all.reduce(0) { $0 + $1.quantity }
        let total = all.reduce(0) { $0 + $1.total }
        return HStack {
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(all.count) lots · \(items) items")
                Text(total, format: .currency(code: job.currencyCode))
                    .font(.system(size: 13, weight: .bold))
            }
        }
        .frame(height: 56, alignment: .topTrailing)
        .padding(.top, 10)
    }

    private var footer: some View {
        HStack {
            Text(job.title)
            Spacer()
            Text("Page \(index + 1) of \(pageCount)")
        }
        .font(.system(size: 8))
        .foregroundStyle(.secondary)
        .frame(height: 28, alignment: .bottom)
    }
}

private struct PrintPicture: View {
    let image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 48, height: 38)
    }
}

private struct ItemText: View {
    let lot: BrickLink.Lot

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).lineLimit(2)
            Text(lot.itemID).font(.system(size: 7.5)).foregroundStyle(.secondary)
        }
    }
}

private struct ClassicRow: View {
    let lot: BrickLink.Lot
    let image: CGImage?
    let currencyCode: String

    var body: some View {
        HStack(spacing: 8) {
            PrintPicture(image: image)
            Text(lot.quantity, format: .number).frame(width: 36, alignment: .trailing)
            ItemText(lot: lot).frame(maxWidth: .infinity, alignment: .leading)
            Text(lot.colorName).lineLimit(2).frame(width: 110, alignment: .leading)
            Text(lot.condition.title).frame(width: 34, alignment: .leading)
            Text(lot.price, format: .currency(code: currencyCode)).frame(width: 52, alignment: .trailing)
            Text(lot.total, format: .currency(code: currencyCode)).frame(width: 58, alignment: .trailing)
        }
        .monospacedDigit()
    }
}

private struct PickRow: View {
    let lot: BrickLink.Lot
    let image: CGImage?

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 0.8).frame(width: 12, height: 12).frame(width: 16)
            Text(lot.remarks).font(.system(size: 10, weight: .semibold)).lineLimit(2).frame(width: 90, alignment: .leading)
            Text(lot.quantity, format: .number).font(.system(size: 13, weight: .bold)).monospacedDigit()
                .frame(width: 36, alignment: .trailing)
            PrintPicture(image: image)
            VStack(alignment: .leading, spacing: 1) {
                Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).lineLimit(1)
                Text("\(lot.itemID) · \(lot.colorName) · \(Text(lot.condition.title))")
                    .font(.system(size: 7.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Sending to a printer

@MainActor
enum PDFPrinter {
    static func print(_ data: Data, jobName: String, actualSize: Bool = false, tape: Bool = false) {
        #if os(macOS)
        guard let document = PDFDocument(data: data) else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        if tape {
            info.paperSize = DrawerLabelLayout.size
            info.orientation = .landscape
            info.scalingFactor = 1
            info.leftMargin = 0
            info.rightMargin = 0
            info.topMargin = 0
            info.bottomMargin = 0
        }
        let operation = document.printOperation(for: info, scalingMode: actualSize ? .pageScaleNone : .pageScaleToFit, autoRotate: !tape)
        operation?.jobTitle = jobName
        operation?.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = jobName
        info.outputType = tape ? .grayscale : .general
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true)
        #endif
    }
}

nonisolated struct PrintFile: FileDocument {
    static let lbx = UTType(filenameExtension: "lbx") ?? .data
    static let readableContentTypes: [UTType] = [.pdf, lbx]
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: Sheet

/// Chooses the paper, previews the first page, then prints or exports a PDF.
struct PrintSheet: View {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var template = PrintTemplate.classicList
    @State private var labelStyle = PartArt.Style.monochrome
    @State private var paper = PaperSize.default
    @State private var selectedOnly = false
    @State private var loadedInput: PictureInput?
    @State private var labelPictures: [String: CGImage] = [:]
    @State private var noParts = false
    @State private var preview: CGImage?
    @State private var pictures: [BrickLink.Picture.Key: CGImage] = [:]
    @State private var exportFile: PrintFile?
    @State private var useTape = false
    @State private var dpi = 180
    @State private var tapeLabels: [CGImage] = []
    @State private var printError: String?

    private var hasSelection: Bool { !model.selection.isEmpty }
    private var tape: Bool { template == .drawerLabels && useTape }
    private var pictureInput: PictureInput {
        PictureInput(template: template, style: labelStyle, selectedOnly: selectedOnly, tapeDPI: tape ? dpi : nil)
    }
    private var canPrint: Bool { loadedInput == pictureInput && !noParts }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Layout", selection: $template) {
                        Text(PrintTemplate.classicList.title).tag(PrintTemplate.classicList)
                        Text(PrintTemplate.drawerLabels.title).tag(PrintTemplate.drawerLabels)
                    }
                    if template == .drawerLabels {
                        Picker("Media", selection: $useTape) {
                            Text("Label Sheets").tag(false)
                            Text("Brother P-touch · 12 mm").tag(true)
                        }
                        .onChange(of: useTape) { if useTape { labelStyle = .shaded } }
                        Picker("Artwork", selection: $labelStyle) {
                            Text("Black & White · Outlines").tag(PartArt.Style.monochrome)
                            Text("Black & White · Shaded").tag(PartArt.Style.shaded)
                            if !tape { Text("Grayscale").tag(PartArt.Style.grayscale) }
                        }
                    }
                    if tape {
                        Picker("Printer Resolution", selection: $dpi) {
                            Text("180 dpi").tag(180)
                            Text("360 dpi").tag(360)
                        }
                    } else {
                        Picker("Paper", selection: $paper) {
                            ForEach(PaperSize.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    if hasSelection {
                        Toggle("Selected Lots Only", isOn: $selectedOnly)
                    }
                } footer: {
                    if tape {
                        Text("Choose 12 mm tape and print at actual size, or open the exported .lbx file in Brother P-touch Editor on a Mac or PC. Each part gets a separate 50 mm label.")
                    } else if template == .drawerLabels {
                        Text("One 50 × 12 mm label per unique part, regardless of color. Print at actual size.")
                    }
                }
                Section {
                    ZStack {
                        if noParts, loadedInput == pictureInput {
                            Text("No parts to label.")
                        } else if tape, canPrint, let first = tapeLabels.first {
                            VStack {
                                Image(decorative: first, scale: 1).resizable().interpolation(.none).scaledToFit()
                                    .padding(8).background(.white)
                                Text("^[\(tapeLabels.count) label](inflect: true)")
                            }
                        } else if !tape, let preview {
                            Image(decorative: preview, scale: 2)
                                .resizable()
                                .scaledToFit()
                                .shadow(radius: 2)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                    .accessibilityLabel(noParts ? "No parts to label." : "Preview of the first page")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Print")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(tape ? "Export P-touch…" : "Export PDF…", systemImage: "square.and.arrow.up") {
                        do {
                            exportFile = try PrintFile(data: tape ? BrotherLabelFile.data(images: tapeLabels) : makeJob().pdfData())
                        } catch { printError = error.localizedDescription }
                    }
                        .disabled(!canPrint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Print…", systemImage: "printer") {
                        let job = makeJob()
                        PDFPrinter.print(tape ? BrotherTape.pdf(tapeLabels) : job.pdfData(), jobName: job.title,
                                         actualSize: template == .drawerLabels, tape: tape)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canPrint)
                }
            }
            .fileExporter(isPresented: Binding { exportFile != nil } set: { if !$0 { exportFile = nil } },
                          document: exportFile, contentType: tape ? PrintFile.lbx : .pdf, defaultFilename: model.document.title) { result in
                switch result {
                case .success: dismiss()
                case .failure(let error): printError = error.localizedDescription
                }
            }
            .alert("Couldn’t Prepare Print Job", isPresented: Binding { printError != nil } set: { if !$0 { printError = nil } }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(printError ?? "")
            }
        }
        .frame(minWidth: 420, idealWidth: 480, minHeight: 560)
        .task(id: pictureInput) { await loadPictures() }
        .task(id: PreviewInput(input: pictureInput, paper: paper, pictures: pictures.count, ready: canPrint)) {
            guard !tape, template != .drawerLabels || canPrint else { return }
            // Debounced: pictures arriving one by one would otherwise re-render the page each time.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            preview = makeJob().pageImage(0)
        }
    }

    private struct PictureInput: Hashable {
        var template: PrintTemplate
        var style: PartArt.Style
        var selectedOnly: Bool
        var tapeDPI: Int?
    }

    private struct PreviewInput: Hashable {
        var input: PictureInput
        var paper: PaperSize
        var pictures: Int
        var ready: Bool
    }

    private func makeJob() -> PrintJob {
        var lots = model.rows.map(\.lot)
        if selectedOnly, hasSelection { lots = lots.filter { model.selection.contains($0.id) } }
        var job = PrintJob(title: model.document.title, currencyCode: model.document.inventory.currencyCode,
                           template: template, paper: paper, lots: lots)
        job.pictures = pictures
        job.labelStyle = labelStyle
        job.labelPictures = labelPictures
        return job
    }

    private func loadPictures() async {
        let input = pictureInput
        loadedInput = nil
        preview = nil
        noParts = false
        labelPictures = [:]
        tapeLabels = []
        var job = makeJob()
        if let dpi = input.tapeDPI {
            let parts = job.orderedLots
            var labels: [CGImage] = []
            for part in parts {
                let images = await DrawerLabelLayout.pictures(ids: [part.itemID], style: input.style, dots: dpi * 64 / 180)
                guard !Task.isCancelled else { return }
                guard let label = BrotherTape.label(part, picture: images[part.itemID], dpi: dpi) else {
                    printError = String(localized: "Couldn’t render the label for \(part.itemID).")
                    return
                }
                labels.append(label)
            }
            tapeLabels = labels
            noParts = labels.isEmpty
        } else if input.template == .drawerLabels {
            await job.loadPictures(from: workspace.pictures)
            guard !Task.isCancelled else { return }
            labelPictures = job.labelPictures
            noParts = job.orderedLots.isEmpty
        } else {
            await LotPictures.load(for: job.lots, from: workspace.pictures) { pictures[$0] = $1 }
        }
        if !Task.isCancelled { loadedInput = input }
    }
}
