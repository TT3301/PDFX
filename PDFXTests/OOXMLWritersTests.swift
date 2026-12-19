import XCTest
@testable import PDFX

final class OOXMLWritersTests: XCTestCase {
    func testSanitizeDropsInvalidControlsAndKeepsValidText() {
        let input = "A\u{0}B\u{0C}C\tD\nE\rF\u{0B}G\u{1F}H\u{FFFE}\u{FFFF}中文"
        XCTAssertEqual(OOXML.sanitize(input), "ABC\tD\nE\rFGH中文")
        XCTAssertEqual(OOXML.sanitize("保留\t换行\n回车\r中文"), "保留\t换行\n回车\r中文")
    }

    func testEscapeEscapesMarkupAndSanitizes() {
        XCTAssertEqual(
            OOXML.escape("a & b < c > d \"e\" 'f'"),
            "a &amp; b &lt; c &gt; d &quot;e&quot; &apos;f&apos;"
        )
        XCTAssertEqual(OOXML.escape("\u{0}中\u{0C}文"), "中文")
    }

    func testDocxPartsAreWellFormedXML() throws {
        let data = DocxWriter.makeDocument(from: "第一段 <tag> & \"quoted\"\n\n第二段\u{0C}结束")
        let entries = TestSupport.storedEntries(in: data)
        let documentXML = try XCTUnwrap(entries["word/document.xml"])
        XCTAssertNil(TestSupport.xmlParseError(in: documentXML))
        let xml = String(decoding: documentXML, as: UTF8.self)
        XCTAssertTrue(xml.contains("&lt;tag&gt;"))
        XCTAssertTrue(xml.contains("&amp;"))
        XCTAssertTrue(xml.contains("第一段"))
        XCTAssertFalse(xml.contains("\u{0C}"))
        for name in ["[Content_Types].xml", "_rels/.rels"] {
            let part = try XCTUnwrap(entries[name], "missing \(name)")
            XCTAssertNil(TestSupport.xmlParseError(in: part), "\(name) should parse")
        }
    }

    func testXlsxPartsAreWellFormedXML() throws {
        let data = XlsxWriter.makeWorkbook(from: "名称\t数量\n苹果\t3\n普通 英文 句子")
        let entries = TestSupport.storedEntries(in: data)
        let parts = [
            "xl/worksheets/sheet1.xml",
            "xl/workbook.xml",
            "xl/styles.xml",
            "[Content_Types].xml",
            "_rels/.rels",
            "xl/_rels/workbook.xml.rels"
        ]
        for name in parts {
            let part = try XCTUnwrap(entries[name], "missing \(name)")
            XCTAssertNil(TestSupport.xmlParseError(in: part), "\(name) should parse")
        }
        let sheet = String(decoding: try XCTUnwrap(entries["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet.contains("A1"))
        XCTAssertTrue(sheet.contains("B1"))
        XCTAssertTrue(sheet.contains("名称"))
    }

    func testSplitColumnsKeepsSingleSpacedSentenceTogether() {
        XCTAssertEqual(XlsxWriter.splitColumns("Hello world this is a sentence"), ["Hello world this is a sentence"])
        XCTAssertEqual(XlsxWriter.splitColumns("A\tB\tC"), ["A", "B", "C"])
        XCTAssertEqual(XlsxWriter.splitColumns("A  B   C"), ["A", "B", "C"])
        XCTAssertEqual(XlsxWriter.splitColumns("名称　数量"), ["名称", "数量"])
        XCTAssertEqual(XlsxWriter.splitColumns("A B  C"), ["A B", "C"])
        XCTAssertEqual(XlsxWriter.splitColumns(""), [""])
    }
}
