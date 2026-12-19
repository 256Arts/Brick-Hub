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

    @Test(arguments: [PartArt.Style.monochrome, .grayscale])
    func printsBundledArtwork(_ style: PartArt.Style) async throws {
        var job = PrintJob(title: "", currencyCode: "USD", template: .drawerLabels, paper: .a4,
                           lots: [part("3001")], labelStyle: style)
        let textOnly = job.pdfData()
        job.labelPictures = await DrawerLabelLayout.pictures(ids: ["3001"], style: style)
        let image = try #require(job.labelPictures["3001"])
        #expect(image.bitsPerPixel == (style == .monochrome ? 1 : 32))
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
}
