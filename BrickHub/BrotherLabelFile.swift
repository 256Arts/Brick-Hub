import CoreGraphics
import Foundation
import zlib

/// P-touch Editor LBX: one fixed-length 12 mm tape sheet per rendered label.
/// The image includes the text so the receiving machine needs no matching fonts.
nonisolated enum BrotherLabelFile {
    enum ExportError: Error { case invalidLabelCount, invalidBitmap }

    static func data(images: [CGImage]) throws -> Data {
        // Classic ZIP has a 16-bit entry count; reserve two entries for the XML.
        guard !images.isEmpty, images.count < Int(UInt16.max) - 2 else { throw ExportError.invalidLabelCount }
        var zip = Archive()
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <pt:document xmlns:pt="http://schemas.brother.info/ptouch/2007/lbx/main"
          xmlns:style="http://schemas.brother.info/ptouch/2007/lbx/style"
          xmlns:image="http://schemas.brother.info/ptouch/2007/lbx/image" version="1.5" generator="Brick Hub">
        <pt:body currentSheet="Sheet 1" direction="LTR">
        """
        for index in images.indices {
            try Task.checkCancellation()
            xml += sheet(index)
        }
        xml += "</pt:body></pt:document>"
        zip.add("label.xml", Data(xml.utf8))
        for (index, image) in images.enumerated() {
            try Task.checkCancellation()
            zip.add("Object\(index).bmp", try bitmap(image))
        }
        let properties = """
        <?xml version="1.0" encoding="UTF-8"?>
        <meta:properties xmlns:meta="http://schemas.brother.info/ptouch/2007/lbx/meta">
          <meta:appName>Brick Hub</meta:appName><meta:numPages>\(images.count)</meta:numPages>
        </meta:properties>
        """
        zip.add("prop.xml", Data(properties.utf8))
        return zip.finish()
    }

    private static func sheet(_ index: Int) -> String {
        // Brother's 12 mm media is 33.6 pt across. Landscape swaps the paper axes.
        let frame = #"x="6.865pt" y="4pt" width="128pt" height="25.6pt""#
        return """
        <style:sheet name="Sheet \(index + 1)">
          <style:paper media="0" width="33.6pt" height="141.73pt" orientation="landscape" autoLength="false"
            marginLeft="4pt" marginRight="4pt" marginTop="5.6pt" marginBottom="5.6pt" format="259" split="1"
            paperColor="#FFFFFF" paperInk="#000000" monochromeDisplay="true" printColorDisplay="false" printColorsID="0"
            backgroundTheme="0" printerID="22832" printerName="Brother PT-1230PC"/>
          <style:cutLine regularCut="0pt" freeCut=""/>
          <style:backGround x="5.6pt" y="4pt" width="130.53pt" height="25.6pt" brushStyle="NULL" brushId="0"
            color="#000000" backColor="#FFFFFF" printColorNumber="1" backPrintColorNumber="0" userPattern="NONE" userPatternId="0"/>
          <pt:objects><image:image>
            <pt:objectStyle \(frame) angle="0" anchor="TOPLEFT" flip="NONE" backColor="#FFFFFF" backPrintColorNumber="0" ropMode="COPYPEN">
              <pt:pen style="NULL" widthX="0.5pt" widthY="0.5pt" color="#000000" printColorNumber="1"/>
              <pt:brush style="NULL" color="#000000" printColorNumber="1" id="0"/>
              <pt:expanded objectName="Image\(index + 1)" ID="0" lock="0" templateMergeTarget="LABELLIST" templateMergeType="NONE"
                templateMergeID="0" linkStatus="NONE" linkID="0"/>
            </pt:objectStyle>
            <image:imageStyle fileName="Object\(index).bmp" originalName="Object\(index).bmp" alignInText="LEFT" firstMerge="true">
              <image:transparent flag="false" color="#FFFFFF"/>
              <image:trimming flag="false" shape="RECTANGLE" trimOrgX="0pt" trimOrgY="0pt" trimOrgWidth="128pt" trimOrgHeight="25.6pt"/>
              <image:orgPos \(frame)/>
              <image:effect effect="NONE" brightness="50" contrast="50" photoIndex="4"/>
              <image:mono operationKind="BINARY" threshold="128" reverse="0" ditherKind="MESH" gamma="100" ditherEdge="0"
                rgbconvProportionRed="30" rgbconvProportionGreen="59" rgbconvProportionBlue="11" rgbconvProportionReversed="0"/>
            </image:imageStyle>
          </image:image></pt:objects>
        </style:sheet>
        """
    }

    /// BMP stores rows bottom-up and aligned to four bytes. Both supported widths
    /// are multiples of 32 pixels, so each packed row already has the right size.
    private static func bitmap(_ image: CGImage) throws -> Data {
        let width = image.width, height = image.height, stride = image.bytesPerRow
        guard (width == 320 && height == 64) || (width == 640 && height == 128),
              image.bitsPerPixel == 1, image.colorSpace?.model == .monochrome,
              let bytes = image.dataProvider?.data as Data?, stride >= width / 8, stride <= bytes.count / height
        else { throw ExportError.invalidBitmap }
        let size = width / 8 * height
        let ppm: UInt32 = width == 320 ? 7087 : 14173
        var bmp = Data("BM".utf8)
        bmp.words([UInt32(62 + size), 0, 62, 40, UInt32(width), UInt32(height)])
        bmp.shorts([1, 1]) // planes, bits per pixel
        bmp.words([0, UInt32(size), ppm, ppm, 2, 0, 0, 0x00FFFFFF])
        for row in (0 ..< height).reversed() {
            let start = row * stride
            bmp.append(bytes[start ..< start + width / 8])
        }
        return bmp
    }

    /// Stored entries with ASCII names, deterministic DOS date 1980-01-01.
    private struct Archive {
        var output = Data()
        var directory = Data()
        var count: UInt16 = 0

        mutating func add(_ name: String, _ contents: Data) {
            let offset = UInt32(output.count), size = UInt32(contents.count)
            let checksum = contents.withUnsafeBytes { bytes in
                UInt32(crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, size))
            }
            var fields = Data()
            fields.shorts([20, 0, 0, 0, 33]) // version, flags, compression, time, date
            fields.words([checksum, size, size])
            fields.shorts([UInt16(name.utf8.count), 0])
            output.words([0x04034b50])
            output.append(fields)
            output.append(contentsOf: name.utf8)
            output.append(contents)
            directory.words([0x02014b50])
            directory.shorts([20])
            directory.append(fields)
            directory.shorts([0, 0, 0])
            directory.words([0, offset])
            directory.append(contentsOf: name.utf8)
            count += 1
        }

        mutating func finish() -> Data {
            let offset = UInt32(output.count)
            output.append(directory)
            output.words([0x06054b50])
            output.shorts([0, 0, count, count])
            output.words([UInt32(directory.count), offset])
            output.shorts([0])
            return output
        }
    }
}

private extension Data {
    nonisolated mutating func shorts(_ values: [UInt16]) {
        for value in values { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    }

    nonisolated mutating func words(_ values: [UInt32]) {
        for value in values { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    }
}
