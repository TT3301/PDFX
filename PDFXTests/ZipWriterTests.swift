import XCTest
@testable import PDFX

final class ZipWriterTests: XCTestCase {
    func testCRC32KnownVector() {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(ZipWriter.crc32(Data()), 0)
    }

    func testEmptyArchiveContainsOnlyEndOfCentralDirectory() {
        let zip = ZipWriter().finalize()
        XCTAssertEqual(zip.count, 22)
        let bytes = [UInt8](zip)
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: 0), 0x06054b50)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: 8), 0)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: 10), 0)
    }

    func testMultipleEntriesCarrySignaturesUTF8FlagAndCRC() {
        var writer = ZipWriter()
        let chineseText = "你好, PDFX"
        writer.add(name: "a.txt", string: "hello")
        writer.add(name: "目录/中文.txt", string: chineseText)
        let data = writer.finalize()
        let bytes = [UInt8](data)

        // First local file header.
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: 0), 0x04034b50)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: 6), 0x0800)
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: 14), ZipWriter.crc32(Data("hello".utf8)))
        let firstDataLength = Int(TestSupport.readUInt32(bytes, at: 18))
        XCTAssertEqual(firstDataLength, 5)
        let firstNameLength = Int(TestSupport.readUInt16(bytes, at: 26))

        // Second local file header starts right after the first entry.
        let secondOffset = 30 + firstNameLength + firstDataLength
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: secondOffset), 0x04034b50)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: secondOffset + 6), 0x0800)
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: secondOffset + 14), ZipWriter.crc32(Data(chineseText.utf8)))
        let secondDataLength = Int(TestSupport.readUInt32(bytes, at: secondOffset + 18))
        let secondNameLength = Int(TestSupport.readUInt16(bytes, at: secondOffset + 26))

        // Central directory follows the entries.
        let centralOffset = secondOffset + 30 + secondNameLength + secondDataLength
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: centralOffset), 0x02014b50)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: centralOffset + 8), 0x0800)

        // End of central directory at the tail.
        let eocdOffset = bytes.count - 22
        XCTAssertEqual(TestSupport.readUInt32(bytes, at: eocdOffset), 0x06054b50)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: eocdOffset + 8), 2)
        XCTAssertEqual(TestSupport.readUInt16(bytes, at: eocdOffset + 10), 2)
        XCTAssertEqual(Int(TestSupport.readUInt32(bytes, at: eocdOffset + 16)), centralOffset)

        let entries = TestSupport.storedEntries(in: data)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries["a.txt"], Data("hello".utf8))
        XCTAssertEqual(entries["目录/中文.txt"], Data(chineseText.utf8))
    }
}
