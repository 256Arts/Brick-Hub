import BrickWorkspace
import CoreGraphics
import Foundation
import ImageIO

/// Offline LDraw projections. Each part has one lighting and outline map, shared by
/// every catalog color and by both print styles. Never put these in the photo cache.
nonisolated enum PartArt {
    enum Style: Hashable, Sendable {
        case monochrome, grayscale, color(BrickLink.RGBA)
    }

    private struct Atlas {
        let data: Data
        let ranges: [String: Range<Int>]

        init?() {
            guard let url = Bundle.main.url(forResource: "PartArt", withExtension: "bin"),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let end = data.range(of: Data([10, 10])) else { return nil }
            var offset = end.upperBound
            var ranges: [String: Range<Int>] = [:]
            for line in String(decoding: data[..<end.lowerBound], as: UTF8.self).split(separator: "\n") {
                let fields = line.split(separator: " ")
                guard fields.count == 2, let size = Int(fields[1]), size > 0, size <= data.count - offset else { return nil }
                ranges[String(fields[0])] = offset ..< offset + size
                offset += size
            }
            self.data = data
            self.ranges = ranges
        }
    }

    private static let atlas = Atlas()

    static func image(id: String, style: Style) -> CGImage? {
        guard let atlas, let range = atlas.ranges[id.lowercased()],
              let source = CGImageSourceCreateWithData(atlas.data.subdata(in: range) as CFData, nil),
              let map = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: map.width, height: map.height, bitsPerComponent: 8,
                                      bytesPerRow: map.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let buffer = context.data else { return nil }
        context.draw(map, in: CGRect(x: 0, y: 0, width: map.width, height: map.height))
        let pixels = buffer.assumingMemoryBound(to: UInt8.self)
        if case .monochrome = style {
            // Pack the outline channel only. No shaded faces, dithering or gray edge pixels.
            let stride = (map.width + 7) / 8
            var bits = Data(repeating: 255, count: stride * map.height)
            for y in 0 ..< map.height {
                for x in 0 ..< map.width where pixels[(y * map.width + x) * 4 + 1] >= 110 {
                    bits[y * stride + x / 8] &= ~(0x80 >> (x % 8))
                }
            }
            guard let provider = CGDataProvider(data: bits as CFData) else { return nil }
            return CGImage(width: map.width, height: map.height, bitsPerComponent: 1, bitsPerPixel: 1,
                           bytesPerRow: stride, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        for i in stride(from: 0, to: map.width * map.height * 4, by: 4) {
            let alpha = Int(pixels[i + 3])
            guard alpha > 0 else { continue }
            let light = Int(pixels[i]), ink = Int(pixels[i + 1])
            if case .color(let rgb) = style {
                // Preserve a highlight even on black, and soften the edges for screens.
                let highlight = max(0, light - alpha * 3 / 4) / 2
                let fill = alpha - ink * 3 / 4
                func channel(_ value: UInt8) -> UInt8 {
                    let lit = Int(value) * (light - highlight) / 255 + highlight
                    return UInt8(lit * fill / alpha)
                }
                pixels[i] = channel(rgb.red)
                pixels[i + 1] = channel(rgb.green)
                pixels[i + 2] = channel(rgb.blue)
            } else {
                let gray = UInt8(light * (alpha - ink) / alpha)
                pixels[i] = gray
                pixels[i + 1] = gray
                pixels[i + 2] = gray
            }
        }
        return context.makeImage()
    }
}

/// Bound decoded image memory independently of the memory-mapped catalog.
actor PartThumbnails {
    static let shared = PartThumbnails()
    private let cache = NSCache<NSString, CGImage>()

    private init() { cache.totalCostLimit = 16 * 1024 * 1024 }

    func image(for key: BrickLink.Picture.Key, rgb: BrickLink.RGBA) -> CGImage? {
        guard key.itemTypeID == "P", !Task.isCancelled else { return nil }
        let name = "\(key.itemID)/\(rgb.red)/\(rgb.green)/\(rgb.blue)" as NSString
        if let image = cache.object(forKey: name) { return image }
        guard let image = PartArt.image(id: key.itemID, style: .color(rgb)) else { return nil }
        cache.setObject(image, forKey: name, cost: image.bytesPerRow * image.height)
        return image
    }
}
