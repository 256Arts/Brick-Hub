import BrickWorkspace
import SwiftUI

/// One printable label, shared by sheet and tape output. Only a single-design drawer
/// gets a part picture: a mixed drawer shouldn't look like it holds just one part.
struct DrawerLabelItem: Identifiable {
    let id: String
    let name: String
    let partID: String?
    let isLocation: Bool

    init(part: BrickLink.Lot) {
        id = part.itemID
        name = part.itemName
        partID = part.itemID
        isLocation = false
    }

    private init(location: String, contents: [BrickLink.Lot]) {
        id = location
        isLocation = true
        if let first = contents.first, first.itemTypeID == "P", !first.itemID.isEmpty,
           contents.allSatisfy({ $0.itemTypeID == "P" && $0.itemID == first.itemID }) {
            partID = first.itemID
            name = first.itemName.isEmpty ? first.itemID : first.itemName
        } else {
            partID = nil
            var seen = Set<String>()
            name = contents.map(\.itemID).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(3).joined(separator: " · ")
        }
    }

    static func locations(in lots: [BrickLink.Lot], separator: String, only: String?) -> [Self] {
        var groups: [String: [BrickLink.Lot]] = [:]
        for lot in lots where lot.status != .exclude {
            for location in lot.locations(separator: separator) where !location.isEmpty && (only == nil || only == location) {
                groups[location, default: []].append(lot)
            }
        }
        return groups.map { Self(location: $0.key, contents: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

/// Work in PDF points. Adjacent labels share a cut line, without gutters.
struct DrawerLabelLayout {
    private static let mm: CGFloat = 72 / 25.4
    static let size = CGSize(width: 50 * mm, height: 12 * mm)
    let columns: Int
    let rows: Int
    var capacity: Int { columns * rows }

    init(paper: PaperSize) {
        columns = Int((paper.size.width - 2 * PrintJob.margin) / Self.size.width)
        rows = Int((paper.size.height - 2 * PrintJob.margin) / Self.size.height)
    }

    @concurrent
    static func pictures(ids: [String], style: PartArt.Style, dots: Int = 160) async -> [String: CGImage] {
        var images: [String: CGImage] = [:]
        for id in ids {
            guard !Task.isCancelled else { return [:] }
            images[id] = PartArt.image(id: id, style: style, dots: dots)
        }
        return images
    }
}

struct DrawerLabelPage: View {
    let paper: PaperSize
    let labels: [DrawerLabelItem]
    let pictures: [String: CGImage]

    var body: some View {
        let layout = DrawerLabelLayout(paper: paper)
        let size = DrawerLabelLayout.size
        ZStack(alignment: .topLeading) {
            ForEach(labels.enumerated(), id: \.element.id) { index, label in
                DrawerLabel(item: label, image: label.partID.flatMap { pictures[$0] }, tape: false)
                    .padding(.horizontal, 4)
                    .frame(width: size.width, height: size.height, alignment: .leading)
                    .border(.black, width: 0.25)
                    .offset(x: CGFloat(index % layout.columns) * size.width, y: CGFloat(index / layout.columns) * size.height)
            }
        }
        .frame(width: CGFloat(layout.columns) * size.width, height: CGFloat(layout.rows) * size.height, alignment: .topLeading)
        .frame(width: paper.size.width, height: paper.size.height)
        .foregroundStyle(.black)
        .background(.white)
    }
}

private struct DrawerLabel: View {
    let item: DrawerLabelItem
    let image: CGImage?
    let tape: Bool

    var body: some View {
        let side: CGFloat = tape ? BrotherTape.printable.height : 29
        HStack(spacing: tape ? 3 : 4) {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(image.bitsPerPixel == 1 ? .none : .high)
                    .frame(width: side, height: side)
            }
            VStack(alignment: .leading, spacing: tape ? 0 : 1) {
                if item.isLocation {
                    Text(item.id).font(.system(size: tape ? 14 : 16, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.45).layoutPriority(1)
                    if !item.name.isEmpty {
                        Text(item.name).font(.system(size: tape ? 7 : 8)).lineLimit(1)
                    }
                } else {
                    if !item.name.isEmpty, item.name != item.id {
                        Text(item.name.replacingOccurrences(of: " x ", with: "×"))
                            .font(.system(size: tape ? 8 : 10, weight: .bold))
                            .lineLimit(2)
                            .frame(maxHeight: tape ? 17 : 20)
                    }
                    Text(item.id).font(.system(size: tape ? 7 : 8, weight: .medium)).lineLimit(1).layoutPriority(1)
                }
            }
            .minimumScaleFactor(tape ? 0.75 : 0.7)
        }
    }
}

/// 64 printable dots across 12 mm tape at 180 dpi, doubled for 360 dpi heads.
/// Print and P-touch Editor receive the same raster so neither has to dither it again.
enum BrotherTape {
    static let printable = CGSize(width: 128, height: 25.6)

    static func label(_ item: DrawerLabelItem, picture: CGImage?, dpi: Int) -> CGImage? {
        let view = DrawerLabel(item: item, image: picture, tape: true)
            .frame(width: printable.width, height: printable.height, alignment: .leading)
            .foregroundStyle(.black).background(.white).environment(\.layoutDirection, .leftToRight)
        let renderer = ImageRenderer(content: view)
        renderer.scale = CGFloat(dpi) / 72
        guard let raster = renderer.cgImage,
              let context = CGContext(data: nil, width: raster.width, height: raster.height, bitsPerComponent: 8,
                                      bytesPerRow: raster.width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let bytes = context.data else { return nil }
        context.draw(raster, in: CGRect(x: 0, y: 0, width: raster.width, height: raster.height))
        let pixels = bytes.assumingMemoryBound(to: UInt8.self)
        return OneBitImage.make(width: raster.width, height: raster.height, diffuse: false) { Int(pixels[$0]) }
    }

    static func pdf(_ images: [CGImage]) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: DrawerLabelLayout.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for image in images {
            context.beginPDFPage(nil)
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: (box.width - printable.width) / 2, y: (box.height - printable.height) / 2,
                                           width: printable.width, height: printable.height))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
