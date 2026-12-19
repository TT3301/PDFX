import Foundation
import XCTest

enum TestSupport {
    static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    /// Extracts stored (uncompressed) entries from a ZIP archive written by `ZipWriter`.
    static func storedEntries(in data: Data) -> [String: Data] {
        let bytes = [UInt8](data)
        var entries: [String: Data] = [:]
        var offset = 0
        while offset + 30 <= bytes.count {
            guard readUInt32(bytes, at: offset) == 0x04034b50 else { break }
            let compression = readUInt16(bytes, at: offset + 8)
            let compressedSize = Int(readUInt32(bytes, at: offset + 18))
            let uncompressedSize = Int(readUInt32(bytes, at: offset + 22))
            let nameLength = Int(readUInt16(bytes, at: offset + 26))
            let extraLength = Int(readUInt16(bytes, at: offset + 28))
            let nameStart = offset + 30
            let nameEnd = nameStart + nameLength
            guard nameEnd <= bytes.count else { break }
            let name = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)
            let dataStart = nameEnd + extraLength
            let payloadSize = compression == 0 ? compressedSize : uncompressedSize
            let dataEnd = dataStart + payloadSize
            guard dataEnd <= bytes.count else { break }
            entries[name] = Data(bytes[dataStart..<dataEnd])
            offset = dataEnd
        }
        return entries
    }

    static func makeTempDirectory(prefix: String = "PDFXTests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Returns the first XML parse error, or nil when the data is well-formed.
    static func xmlParseError(in data: Data) -> Error? {
        let parser = XMLParser(data: data)
        let recorder = XMLParseRecorder()
        parser.delegate = recorder
        parser.parse()
        return recorder.parseError ?? parser.parserError
    }
}

final class XMLParseRecorder: NSObject, XMLParserDelegate {
    private(set) var parseError: Error?

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if self.parseError == nil {
            self.parseError = parseError
        }
    }
}
