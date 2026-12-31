import PDFKit
import Testing
@testable import BrickHub

@MainActor
struct BagLabelTests {
    private let set = BagLabelSet(id: "10497-1", name: "Galaxy Explorer")

    @Test(arguments: BagLabelSize.allCases)
    func oneNumberedPagePerBag(_ size: BagLabelSize) throws {
        let expected: CGSize = switch size {
        case .small: CGSize(width: 50 * 72 / 25.4, height: 25 * 72 / 25.4)
        case .medium: CGSize(width: 62 * 72 / 25.4, height: 29 * 72 / 25.4)
        case .large: CGSize(width: 288, height: 144)
        }
        let picture = try #require(PartArt.image(id: "3001", style: .grayscale, dots: 120))
        let job = BagLabelJob(set: set, count: 3, size: size, thumbnail: picture)
        let pdf = try #require(PDFDocument(data: job.pdfData()))
        #expect(pdf.pageCount == 3)
        for index in 0..<pdf.pageCount {
            let page = try #require(pdf.page(at: index))
            let bounds = page.bounds(for: .mediaBox)
            #expect(abs(bounds.width - expected.width) < 0.01)
            #expect(abs(bounds.height - expected.height) < 0.01)
            let text = try #require(page.string)
            #expect(text.contains(set.id))
            #expect(text.contains("Galaxy"))
            #expect(text.contains("Explorer"))
            #expect(text.contains("\(index + 1)/3"))
        }
        let preview = try #require(job.preview(number: 2))
        #expect(abs(CGFloat(preview.width) - expected.width * 4) < 1)
        #expect(abs(CGFloat(preview.height) - expected.height * 4) < 1)
    }

    @Test func singleBagWithoutPicture() throws {
        let job = BagLabelJob(set: set, count: 1, size: .small, thumbnail: nil)
        let pdf = try #require(PDFDocument(data: job.pdfData()))
        #expect(pdf.pageCount == 1)
        let text = try #require(pdf.string)
        #expect(text.contains(set.id))
        #expect(text.contains("1/1"))
    }
}
