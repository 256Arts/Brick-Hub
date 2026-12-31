import BrickWorkspace
import Foundation
import Testing
@testable import BrickHub

@MainActor struct OrderDistributionTests {
    @Test func splitLotsAppearOncePerDestinationAndUndoTogether() async throws {
        let folder = URL.cachesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func part(_ quantity: Int) -> BrickLink.Lot {
            var lot = BrickLink.Lot(reference: .unresolved(.init(itemTypeID: "P", itemID: "3001", colorID: 5)))
            lot.quantity = quantity
            return lot
        }
        var documents: [InventoryDocument] = []
        for name in ["A.bsx", "B.bsx"] {
            var inventory = BrickLink.Inventory(lots: [part(1), part(2)])
            inventory.purpose = .build
            let url = folder.appending(path: name)
            try inventory.bsxData(changelogID: 0).write(to: url)
            let document = InventoryDocument(id: .library(name), fileURL: url)
            document.autosaveDelay = nil
            document.undoManager.groupsByEvent = false
            await document.load(catalog: nil)
            documents.append(document)
        }
        let preview = DistributionPreview(order: [part(8)], documents: documents)
        #expect(preview.sections.map(\.title) == ["A", "B"])
        #expect(preview.sections.map { $0.parts.map(\.quantity) } == [[3], [3]])
        #expect(preview.leftovers.map(\.quantity) == [2])
        try preview.distribution.apply()
        #expect(documents.allSatisfy { $0.inventory.lots.map(\.have) == [1, 2] })
        try preview.distribution.undo()
        #expect(documents.allSatisfy { $0.inventory.lots.map(\.have) == [0, 0] })
    }
}
