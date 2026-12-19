import BrickWorkspace
import PDFKit
import Testing
@testable import BrickHub

@MainActor
struct DrawerLabelTests {
    private func part(_ id: String) -> BrickLink.Lot {
        BrickLink.Lot(reference: .unresolved(.init(itemTypeID: "P", itemID: id)))
    }

    @Test func uniqueIncludedPartsKeepInventoryOrder() {
        var used = part("3023")
        used.condition = .used
        var excluded = part("3002")
        excluded.status = .exclude
        let set = BrickLink.Lot(reference: .unresolved(.init(itemTypeID: "S", itemID: "123-1")))
        let job = PrintJob(title: "", currencyCode: "USD", template: .drawerLabels, paper: .letter,
                           lots: [part("3023"), part("3001"), used, excluded, set, part("")])
        #expect(job.orderedLots.map(\.itemID) == ["3023", "3001"])
    }

    @Test(arguments: [180, 360])
    func tapeUsesNativeDotsAndOnePagePerLabel(_ dpi: Int) throws {
        let dots = dpi * 64 / 180
        let outline = try #require(PartArt.image(id: "3001", style: .monochrome, dots: dots))
        let shaded = try #require(PartArt.image(id: "3001", style: .shaded, dots: dots))
        let lines = try #require(outline.dataProvider?.data) as Data
        let ink = try #require(shaded.dataProvider?.data) as Data
        #expect(shaded.bitsPerPixel == 1)
        #expect(zip(lines, ink).allSatisfy { ($0 & $1) == $1 })
        #expect(lines != ink)
        let label = try #require(BrotherTape.label(DrawerLabelItem(part: part("3001")), picture: shaded, dpi: dpi))
        #expect(label.width == 5 * dots)
        #expect(label.height == dots)
        #expect(label.bitsPerPixel == 1)
        let pdf = try #require(PDFDocument(data: BrotherTape.pdf([label, label])))
        #expect(pdf.pageCount == 2)
        let size = try #require(pdf.page(at: 0)?.bounds(for: .mediaBox).size)
        #expect(abs(size.width * 25.4 / 72 - 50) < 0.01)
        #expect(abs(size.height * 25.4 / 72 - 12) < 0.01)
        let file = try BrotherLabelFile.data(images: [label])
        #expect(!file.isEmpty)
    }

    @Test(arguments: [PartArt.Style.monochrome, .shaded, .grayscale])
    func printsBundledArtwork(_ style: PartArt.Style) async throws {
        var job = PrintJob(title: "", currencyCode: "USD", template: .drawerLabels, paper: .a4,
                           lots: [part("3001")], labelStyle: style)
        let textOnly = job.pdfData()
        job.labelPictures = await DrawerLabelLayout.pictures(ids: ["3001"], style: style)
        let image = try #require(job.labelPictures["3001"])
        #expect(image.bitsPerPixel == (style == .grayscale ? 32 : 1))
        let data = job.pdfData()
        #expect(data.count > textOnly.count)
        let page = try #require(PDFDocument(data: data)?.page(at: 0))
        #expect(page.string?.contains("3001") == true)
    }

    @Test(arguments: PaperSize.allCases)
    func paginationAndTextFallback(_ paper: PaperSize) throws {
        let capacity = paper == .letter ? 60 : 66
        let lots = (0...capacity).map { part("missing\($0)") }
        let job = PrintJob(title: "", currencyCode: "USD", template: .drawerLabels, paper: paper, lots: lots)
        #expect(job.pages.map(\.count) == [capacity, 1])
        let pdf = try #require(PDFDocument(data: job.pdfData()))
        #expect(pdf.pageCount == 2)
        #expect(pdf.page(at: 1)?.string?.contains("missing\(capacity)") == true)
    }

    @Test func labelsUseNamedLocationsAndRespectScope() throws {
        var first = part("3001")
        first.remarks = "A10; A2; A10"
        var second = part("3023")
        second.remarks = "A2"
        var excluded = part("3003")
        excluded.remarks = "B1; A10"
        excluded.status = .exclude
        var job = PrintJob(title: "", currencyCode: "USD", template: .locationLabels, paper: .a4,
                           lots: [first, second, excluded, part("3005")], separator: "; ")
        #expect(job.labels.map(\.id) == ["A2", "A10"])
        #expect(job.labels.first?.name == "3001 · 3023")
        #expect(job.labels.first?.partID == nil)
        #expect(job.labels.last?.partID == "3001")
        let pdf = try #require(PDFDocument(data: job.pdfData()))
        #expect(pdf.string?.contains("A10") == true)
        #expect(pdf.string?.contains("A2") == true)
        job.location = "A10"
        #expect(job.labels.map(\.id) == ["A10"])
        let item = try #require(job.labels.first)
        let tape = try #require(BrotherTape.label(item, picture: nil, dpi: 180))
        #expect(tape.bitsPerPixel == 1)
        #expect(try !BrotherLabelFile.data(images: [tape]).isEmpty)
        job.lots = [second]
        #expect(job.pages.isEmpty)
    }
}
