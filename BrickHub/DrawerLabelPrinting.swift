import BrickWorkspace
import SwiftUI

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
    static func pictures(ids: [String], style: PartArt.Style) async -> [String: CGImage] {
        var images: [String: CGImage] = [:]
        for id in ids {
            guard !Task.isCancelled else { return [:] }
            images[id] = PartArt.image(id: id, style: style)
        }
        return images
    }
}

struct DrawerLabelPage: View {
    let paper: PaperSize
    let lots: [BrickLink.Lot]
    let pictures: [String: CGImage]
    let style: PartArt.Style

    var body: some View {
        let layout = DrawerLabelLayout(paper: paper)
        let size = DrawerLabelLayout.size
        ZStack(alignment: .topLeading) {
            ForEach(lots.enumerated(), id: \.element.id) { index, lot in
                DrawerLabel(name: lot.itemName, number: lot.itemID, image: pictures[lot.itemID], style: style)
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
    let name: String
    let number: String
    let image: CGImage?
    let style: PartArt.Style

    var body: some View {
        HStack(spacing: 4) {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(style == .monochrome ? .none : .high)
                    .frame(width: 29, height: 29)
            }
            VStack(alignment: .leading, spacing: 1) {
                if !name.isEmpty, name != number {
                    Text(name.replacingOccurrences(of: " x ", with: "×"))
                        .font(.system(size: 10, weight: .bold))
                        .lineLimit(2)
                        .frame(maxHeight: 20)
                }
                Text(number)
                    .font(.system(size: 8, weight: .medium))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 4)
    }
}
