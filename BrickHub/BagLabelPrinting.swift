import BrickWorkspace
import SwiftUI

struct BagLabelSet: Hashable {
    let id: String
    let name: String
}

enum BagLabelSize: CaseIterable, Identifiable {
    case small, medium, large

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .small: "50 × 25 mm"
        case .medium: "62 × 29 mm"
        case .large: "4 × 2 in"
        }
    }

    var points: CGSize {
        let mm: CGFloat = 72 / 25.4
        switch self {
        case .small: return CGSize(width: 50 * mm, height: 25 * mm)
        case .medium: return CGSize(width: 62 * mm, height: 29 * mm)
        case .large: return CGSize(width: 4 * 72, height: 2 * 72)
        }
    }
}

struct BagLabelJob {
    let set: BagLabelSet
    let count: Int
    let size: BagLabelSize
    let thumbnail: CGImage?

    func pdfData() -> Data {
        PrintPDF.data(size: size.points, pageCount: count) { index in
            BagLabel(job: self, number: index + 1)
        }
    }

    func preview(number: Int) -> CGImage? {
        let renderer = ImageRenderer(content: BagLabel(job: self, number: number))
        renderer.scale = 4
        return renderer.cgImage
    }
}

/// Fixed typography relative to the physical label, independent of the screen's text size.
private struct BagLabel: View {
    let job: BagLabelJob
    let number: Int

    var body: some View {
        let size = job.size.points
        let unit = size.height / 10
        HStack(spacing: unit) {
            if let thumbnail = job.thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
                    .frame(width: size.width * 0.32)
            }
            VStack(alignment: .leading, spacing: unit * 0.3) {
                Text(job.set.id).font(.system(size: unit * 1.9, weight: .bold))
                    .lineLimit(1).layoutPriority(1)
                if !job.set.name.isEmpty {
                    Text(job.set.name).font(.system(size: unit * 1.35, weight: .medium)).lineLimit(2)
                }
                Text("Bag \(number)/\(job.count)").font(.system(size: unit * 2.1, weight: .heavy))
                    .monospacedDigit().lineLimit(1).layoutPriority(1)
            }
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(unit * 0.7)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.black).background(.white)
        .environment(\.colorScheme, .light)
    }
}

/// A build may already have been parted out, so a set lot isn't required.
struct BagLabelSheet: View {
    let set: BagLabelSet?
    @Environment(\.dismiss) private var dismiss
    @State private var chosenSet: BagLabelSet?

    var body: some View {
        NavigationStack {
            Group {
                if let set {
                    BagLabelOptions(set: set)
                } else {
                    BagLabelSetPicker(selection: $chosenSet)
                        .navigationDestination(item: $chosenSet) { BagLabelOptions(set: $0) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 520, minHeight: 420, idealHeight: 540)
    }
}

private struct BagLabelSetPicker: View {
    @Binding var selection: BagLabelSet?
    @Environment(Workspace.self) private var workspace
    @State private var browser = ItemBrowserModel(fixedTypeID: "S")

    var body: some View {
        ItemBrowser(model: browser, choose: choose)
            .navigationTitle("Choose a Set")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") { browser.selectedItem.map(choose) }
                        .disabled(browser.selectedItem == nil)
                }
            }
            .task { await browser.start(workspace: workspace) }
    }

    private func choose(_ item: BrickLink.Item) {
        selection = BagLabelSet(id: item.id, name: item.name)
    }
}

private struct BagLabelOptions: View {
    let set: BagLabelSet
    @Environment(Workspace.self) private var workspace
    @State private var size = BagLabelSize.medium
    @State private var count = 1
    @State private var thumbnail: CGImage?
    @State private var loading = true
    @State private var printer = PDFPrinter()

    var body: some View {
        let job = BagLabelJob(set: set, count: count, size: size, thumbnail: thumbnail)
        Form {
            Section {
                Stepper("Bags: \(count)", value: $count, in: 1...999)
                Picker("Label Size", selection: $size) {
                    ForEach(BagLabelSize.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Print one page per bag. Choose matching label stock and print at actual size.")
            }
            Section("Preview") {
                BagLabelPreview(job: job)
                if loading {
                    ProgressView("Loading Picture…")
                } else if thumbnail == nil {
                    Text("Picture unavailable. Labels will print without it.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Bag Labels")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Print…") {
                    printer.print(job.pdfData(), jobName: String(localized: "Bag Labels – \(set.id)"), media: .bagLabel)
                }
                .background(printer.anchor)
                .keyboardShortcut(.defaultAction)
                .disabled(loading)
            }
        }
        .task(id: set.id) {
            loading = true
            let key = BrickLink.Picture.Key(itemTypeID: "S", itemID: set.id, colorID: 0)
            let cached = await workspace.pictures.cachedPicture(for: key)?.makeImage()
            if let cached {
                thumbnail = cached
            } else {
                thumbnail = try? await workspace.pictures.picture(for: key).makeImage()
            }
            loading = false
        }
    }
}

private struct BagLabelPreview: View {
    let job: BagLabelJob
    @State private var number = 1

    var body: some View {
        let page = min(number, job.count)
        if let image = job.preview(number: page) {
            Image(decorative: image, scale: 4).resizable().scaledToFit()
                .shadow(radius: 2).padding(4)
                .accessibilityLabel("\(job.set.id), \(job.set.name), bag \(page) of \(job.count)")
        }
        Stepper("Page \(page) of \(job.count)", value: $number, in: 1...job.count)
            .onChange(of: job.count) { number = min(number, job.count) }
    }
}
