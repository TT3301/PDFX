import Foundation
import PDFKit
import UIKit

@MainActor
enum ScanService {
    static func makePDF(from images: [UIImage], title: String) throws -> URL {
        let url = DocumentStore.uniqueURL(named: "\(title).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: url) { context in
            for image in images {
                context.beginPage()
                let page = context.pdfContextBounds
                let size = image.size
                guard size.width > 0, size.height > 0 else { continue }
                let scale = min(page.width / size.width, page.height / size.height)
                let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
                let rect = CGRect(
                    x: (page.width - drawSize.width) / 2,
                    y: (page.height - drawSize.height) / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
                image.draw(in: rect)
            }
        }
        DocumentStore.notifyChange()
        return url
    }
}

@MainActor
enum ConversionService {
    enum Format {
        case word
        case excel
    }

    static func convert(document: PDFDocument, title: String, format: Format) async throws -> URL {
        let text = try await extractText(from: document)
        let data: Data
        let ext: String
        switch format {
        case .word:
            data = DocxWriter.makeDocument(from: text)
            ext = "docx"
        case .excel:
            data = XlsxWriter.makeWorkbook(from: text)
            ext = "xlsx"
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(title).\(ext)")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func extractText(from document: PDFDocument) async throws -> String {
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let direct = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !direct.isEmpty {
                pages.append(direct)
                continue
            }
            let image = page.thumbnail(of: CGSize(width: 1600, height: 2000), for: .mediaBox)
            if let cgImage = image.cgImage {
                let recognized = try await OCRService.recognizeText(in: cgImage)
                pages.append(recognized)
            } else {
                pages.append("")
            }
        }
        return pages.joined(separator: "\n\n")
    }
}
