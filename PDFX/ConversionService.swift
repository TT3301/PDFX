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

enum ConversionService {
    enum Format: Sendable {
        case word
        case excel
    }

    enum ConversionError: LocalizedError {
        case openFailed
        case locked

        var errorDescription: String? {
            switch self {
            case .openFailed:
                return "无法打开该 PDF。"
            case .locked:
                return "该 PDF 已加密，需要密码才能转换。"
            }
        }
    }

    /// Runs entirely off the main actor: the PDF is reopened from disk inside a
    /// detached task so large documents never block the reader UI.
    static func convert(url: URL, password: String?, title: String, format: Format) async throws -> URL {
        try await Task.detached(priority: .userInitiated) { () throws -> URL in
            guard let document = PDFDocument(url: url) else { throw ConversionError.openFailed }
            if document.isLocked {
                guard let password, !password.isEmpty, document.unlock(withPassword: password) else {
                    throw ConversionError.locked
                }
            }
            var pages: [String] = []
            for index in 0..<document.pageCount {
                if Task.isCancelled { throw CancellationError() }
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
            let text = pages.joined(separator: "\n\n")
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
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(ConversionService.safeFileName(title)).\(ext)")
            try data.write(to: output, options: .atomic)
            return output
        }.value
    }

    /// Replaces path separators so titles can never escape the temp directory.
    static func safeFileName(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "\0", with: "_")
        return cleaned.isEmpty ? "PDFX" : cleaned
    }
}
