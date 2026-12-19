import PDFKit
import UIKit
import XCTest
@testable import PDFX

final class PDFCoreTests: XCTestCase {
    @MainActor
    func testAddLineUsesLocalCoordinatesRelativeToBoundsOrigin() throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 800), for: .mediaBox)

        let annotation = try XCTUnwrap(PDFAnnotationService.addLine(
            from: CGPoint(x: 100, y: 200),
            to: CGPoint(x: 300, y: 400),
            page: page,
            color: .systemRed,
            lineWidth: 2
        ))
        XCTAssertEqual(annotation.bounds.origin.x, 98, accuracy: 0.001)
        XCTAssertEqual(annotation.bounds.origin.y, 198, accuracy: 0.001)
        XCTAssertEqual(annotation.bounds.width, 204, accuracy: 0.001)
        XCTAssertEqual(annotation.bounds.height, 204, accuracy: 0.001)
        XCTAssertEqual(annotation.startPoint.x, 2, accuracy: 0.001)
        XCTAssertEqual(annotation.startPoint.y, 2, accuracy: 0.001)
        XCTAssertEqual(annotation.endPoint.x, 202, accuracy: 0.001)
        XCTAssertEqual(annotation.endPoint.y, 202, accuracy: 0.001)
        XCTAssertTrue(page.annotations.contains(annotation))

        let reversed = try XCTUnwrap(PDFAnnotationService.addLine(
            from: CGPoint(x: 300, y: 400),
            to: CGPoint(x: 100, y: 200),
            page: page,
            color: .systemRed,
            lineWidth: 2
        ))
        XCTAssertEqual(reversed.startPoint.x, 202, accuracy: 0.001)
        XCTAssertEqual(reversed.startPoint.y, 202, accuracy: 0.001)
        XCTAssertEqual(reversed.endPoint.x, 2, accuracy: 0.001)
        XCTAssertEqual(reversed.endPoint.y, 2, accuracy: 0.001)
    }

    @MainActor
    func testSplitSheetParseRanges() throws {
        XCTAssertEqual(try SplitSheet.parseRanges("1-3, 4, 6-7", pageCount: 10), [[0, 1, 2], [3], [5, 6]])
        XCTAssertEqual(try SplitSheet.parseRanges("1-2，3", pageCount: 3), [[0, 1], [2]])
        XCTAssertEqual(try SplitSheet.parseRanges(" 2 , 2-3 ", pageCount: 3), [[1], [1, 2]])

        for input in ["", "   ", " , "] {
            XCTAssertThrowsError(try SplitSheet.parseRanges(input, pageCount: 10), "input: \(input)") { error in
                guard case SplitSheet.SplitError.empty = error else {
                    return XCTFail("expected empty, got \(error)")
                }
            }
        }

        for token in ["0-2", "1-11", "5-2", "abc", "1-", "-3", "1--2"] {
            XCTAssertThrowsError(try SplitSheet.parseRanges(token, pageCount: 10), token) { error in
                guard case SplitSheet.SplitError.invalidToken(_) = error else {
                    return XCTFail("expected invalidToken for \(token), got \(error)")
                }
            }
        }
    }

    func testPDFiumTextDocumentRejectsEmptyDataWithoutCrashing() {
        XCTAssertThrowsError(try PDFiumTextDocument(data: Data(), password: nil)) { error in
            guard case PDFiumError.loadFailed = error else {
                return XCTFail("expected loadFailed, got \(error)")
            }
        }
    }
}
