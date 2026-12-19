import CoreGraphics
import Foundation
import ImageIO
import Testing
import zlib
@testable import BrickHub

struct BrotherLabelFileTests {
    private func sample(width: Int) throws -> CGImage {
        let height = width / 5, stride = width / 8 + 4
        var bytes = Data(repeating: 255, count: height * stride)
        bytes[0] = 0x7f
        bytes[(height - 1) * stride] = 0xfc
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        return try #require(CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1,
                                    bytesPerRow: stride, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    @Test func batchArchive() throws {
        let archive = try BrotherLabelFile.data(images: [sample(width: 320), sample(width: 640)])
        func integer(_ offset: Int, size: Int = 4) -> Int {
            archive[offset ..< offset + size].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        let end = archive.count - 22
        #expect(integer(end) == 0x06054b50)
        #expect(integer(end + 10, size: 2) == 4)
        var cursor = integer(end + 16)
        var files: [String: Data] = [:]
        for _ in 0 ..< 4 {
            try #require(integer(cursor) == 0x02014b50)
            let length = integer(cursor + 28, size: 2)
            let name = String(decoding: archive[cursor + 46 ..< cursor + 46 + length], as: UTF8.self)
            let local = integer(cursor + 42)
            try #require(integer(local) == 0x04034b50)
            #expect(integer(local + 8, size: 2) == 0)
            let start = local + 30 + length, count = integer(local + 18)
            let bytes = archive.subdata(in: start ..< start + count)
            let checksum = bytes.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(count)) }
            #expect(integer(local + 14) == Int(checksum))
            #expect(integer(cursor + 16) == Int(checksum))
            files[name] = bytes
            cursor += 46 + length
        }
        #expect(cursor == end)
        let label = try #require(files["label.xml"])
        let properties = try #require(files["prop.xml"])
        #expect(XMLParser(data: label).parse())
        #expect(XMLParser(data: properties).parse())
        let xml = String(decoding: label, as: UTF8.self)
        #expect(xml.components(separatedBy: "<style:sheet ").count == 3)
        for (index, width) in [320, 640].enumerated() {
            let name = "Object\(index).bmp"
            #expect(xml.contains("fileName=\"\(name)\""))
            let bmp = try #require(files[name])
            let source = try #require(CGImageSourceCreateWithData(bmp as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == width)
            #expect(image.height == width / 5)
            #expect(bmp[28] == 1)
            #expect(bmp.count == 62 + width / 8 * image.height)
            #expect(bmp[62] == 0xfc)
            #expect(bmp[bmp.count - width / 8] == 0x7f)
        }
    }

    @Test func rejectsEmptyOrWrongSize() throws {
        #expect(throws: BrotherLabelFile.ExportError.invalidLabelCount) { try BrotherLabelFile.data(images: []) }
        let image = try sample(width: 160)
        #expect(throws: BrotherLabelFile.ExportError.invalidBitmap) { try BrotherLabelFile.data(images: [image]) }
    }
}
