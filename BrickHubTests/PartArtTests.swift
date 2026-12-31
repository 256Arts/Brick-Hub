import BrickWorkspace
import CoreGraphics
import Foundation
import Testing
@testable import BrickHub

struct PartArtTests {
    @Test(arguments: ["3001", "3023", "3039", "3700", "4070", "3648"])
    func blackAndWhiteUsesOnlyInkAndPaper(_ id: String) throws {
        let image = try #require(PartArt.image(id: id, style: .monochrome))
        #expect(image.bitsPerPixel == 1)
        #expect(!image.shouldInterpolate)
        let data = try #require(image.dataProvider?.data) as Data
        let black = data.reduce(0) { $0 + 8 - $1.nonzeroBitCount }
        #expect(black > 100)
        #expect(black < image.width * image.height / 2)
    }

    @Test func coloredImagesFollowTheLotAndKeepTransparency() async throws {
        let key = BrickLink.Picture.Key(itemTypeID: "P", itemID: "3001", colorID: 5)
        let red = BrickLink.RGBA(red: 200, green: 10, blue: 10)
        let blue = BrickLink.RGBA(red: 10, green: 10, blue: 200)
        let first = await PartThumbnails.shared.image(for: key, rgb: red)
        let second = await PartThumbnails.shared.image(for: key, rgb: blue)
        let redBytes = try #require(first?.dataProvider?.data) as Data
        let blueBytes = try #require(second?.dataProvider?.data) as Data
        #expect(redBytes[3] == 0)
        let i = try #require(stride(from: 0, to: redBytes.count, by: 4).first { redBytes[$0] > 120 })
        #expect(redBytes[i] > redBytes[i + 2])
        #expect(blueBytes[i] < blueBytes[i + 2])
    }

    @Test func noSubstitutionForSetsOrMissingParts() async {
        for (type, id) in [(Character("S"), "3001"), ("P", "3001-not-in-library")] {
            let key = BrickLink.Picture.Key(itemTypeID: type, itemID: id, colorID: 5)
            let image = await PartThumbnails.shared.image(for: key, rgb: .init(red: 200, green: 10, blue: 10))
            #expect(image == nil)
        }
    }
}
