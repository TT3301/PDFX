import Foundation

enum PDFiumError: LocalizedError {
    case loadFailed
    case pageLoadFailed
    case textPageLoadFailed
    case objectNotFound
    case setTextFailed
    case saveFailed
    case emptyText

    var errorDescription: String? {
        switch self {
        case .loadFailed:
            return "PDFium 无法打开该 PDF。"
        case .pageLoadFailed:
            return "无法加载页面。"
        case .textPageLoadFailed:
            return "无法读取页面文字层。"
        case .objectNotFound:
            return "找不到要编辑的文本对象。"
        case .setTextFailed:
            return "替换文本对象失败。"
        case .saveFailed:
            return "保存编辑后的 PDF 失败。"
        case .emptyText:
            return "文本不能为空。"
        }
    }
}

struct PDFTextRun: Identifiable, Hashable {
    let pageIndex: Int
    let text: String
    let bounds: CGRect
    let charStart: Int
    let charCount: Int

    var id: String {
        "\(pageIndex)-\(charStart)"
    }
}

/// Edits existing PDF text objects through PDFium's text API.
/// This changes the original text object; it does not add an overlay.
final class PDFiumTextDocument {
    private static let initializeLibrary: Void = {
        FPDF_InitLibrary()
    }()

    private let data: Data
    private let document: FPDF_DOCUMENT

    init(data: Data, password: String?) throws {
        _ = Self.initializeLibrary
        self.data = data
        let loaded = data.withUnsafeBytes { buffer -> FPDF_DOCUMENT? in
            guard let base = buffer.baseAddress else { return nil }
            if let password, !password.isEmpty {
                return password.withCString { pointer in
                    FPDF_LoadMemDocument(base, Int32(buffer.count), pointer)
                }
            }
            return FPDF_LoadMemDocument(base, Int32(buffer.count), nil)
        }
        guard let loaded else { throw PDFiumError.loadFailed }
        document = loaded
    }

    deinit {
        FPDF_CloseDocument(document)
    }

    func runs() throws -> [PDFTextRun] {
        var output: [PDFTextRun] = []
        let pageCount = Int(FPDF_GetPageCount(document))
        for pageIndex in 0..<pageCount {
            guard let page = FPDF_LoadPage(document, Int32(pageIndex)) else { continue }
            defer { FPDF_ClosePage(page) }
            guard let textPage = FPDFText_LoadPage(page) else { continue }
            defer { FPDFText_ClosePage(textPage) }

            let charCount = Int(FPDFText_CountChars(textPage))
            var currentObject: FPDF_PAGEOBJECT?
            var startIndex = 0
            var index = 0
            while index < charCount {
                let object = FPDFText_GetTextObject(textPage, Int32(index))
                if currentObject == nil {
                    currentObject = object
                    startIndex = index
                } else if object != currentObject {
                    if let object = currentObject,
                       let run = makeRun(textPage: textPage, pageIndex: pageIndex, object: object, start: startIndex, count: index - startIndex) {
                        output.append(run)
                    }
                    currentObject = object
                    startIndex = index
                }
                index += 1
            }
            if let object = currentObject,
               let run = makeRun(textPage: textPage, pageIndex: pageIndex, object: object, start: startIndex, count: charCount - startIndex) {
                output.append(run)
            }
        }
        return output
    }

    func replaceText(in run: PDFTextRun, with newText: String, fitToOriginalWidth: Bool = true) throws -> Data {
        guard !newText.isEmpty else { throw PDFiumError.emptyText }
        guard let page = FPDF_LoadPage(document, Int32(run.pageIndex)) else {
            throw PDFiumError.pageLoadFailed
        }
        defer { FPDF_ClosePage(page) }
        guard let textPage = FPDFText_LoadPage(page) else {
            throw PDFiumError.textPageLoadFailed
        }
        guard let object = FPDFText_GetTextObject(textPage, Int32(run.charStart)) else {
            FPDFText_ClosePage(textPage)
            throw PDFiumError.objectNotFound
        }

        var originalLeft: Float = 0
        var originalBottom: Float = 0
        var originalRight: Float = 0
        var originalTop: Float = 0
        let hasOriginalBounds = FPDFPageObj_GetBounds(object, &originalLeft, &originalBottom, &originalRight, &originalTop) != 0
        let originalWidth = originalRight - originalLeft

        var utf16 = Array(newText.utf16)
        utf16.append(0)
        let success = utf16.withUnsafeBufferPointer { buffer in
            FPDFText_SetText(object, buffer.baseAddress)
        }
        guard success != 0 else {
            FPDFText_ClosePage(textPage)
            throw PDFiumError.setTextFailed
        }

        if fitToOriginalWidth, hasOriginalBounds, originalWidth > 0 {
            var newLeft: Float = 0
            var newBottom: Float = 0
            var newRight: Float = 0
            var newTop: Float = 0
            if FPDFPageObj_GetBounds(object, &newLeft, &newBottom, &newRight, &newTop) != 0 {
                let newWidth = newRight - newLeft
                if newWidth > originalWidth {
                    var fontSize: Float = 0
                    if FPDFTextObj_GetFontSize(object, &fontSize) != 0, fontSize > 0 {
                        _ = FPDFTextObj_SetFontSize(object, fontSize * (originalWidth / newWidth))
                    }
                }
            }
        }

        FPDFText_ClosePage(textPage)
        guard FPDFPage_GenerateContent(page) != 0 else {
            throw PDFiumError.saveFailed
        }

        var outputData: UnsafeMutablePointer<UInt8>?
        var outputSize = 0
        let saved = pdfx_save_to_memory(document, &outputData, &outputSize)
        guard saved != 0, let outputData else { throw PDFiumError.saveFailed }
        defer { pdfx_free_memory(outputData) }
        return Data(bytes: outputData, count: outputSize)
    }

    private func makeRun(textPage: FPDF_TEXTPAGE, pageIndex: Int, object: FPDF_PAGEOBJECT, start: Int, count: Int) -> PDFTextRun? {
        guard count > 0 else { return nil }
        var buffer = [UInt16](repeating: 0, count: count + 1)
        var written = 0
        buffer.withUnsafeMutableBufferPointer { pointer in
            written = Int(FPDFText_GetText(textPage, Int32(start), Int32(count), pointer.baseAddress))
        }
        let length = max(0, written - 1)
        guard length > 0 else { return nil }
        let text = String(utf16CodeUnits: buffer, count: min(length, buffer.count))
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var left: Float = 0
        var bottom: Float = 0
        var right: Float = 0
        var top: Float = 0
        guard FPDFPageObj_GetBounds(object, &left, &bottom, &right, &top) != 0 else { return nil }
        let bounds = CGRect(
            x: CGFloat(left),
            y: CGFloat(bottom),
            width: CGFloat(right - left),
            height: CGFloat(top - bottom)
        )
        return PDFTextRun(
            pageIndex: pageIndex,
            text: trimmed,
            bounds: bounds,
            charStart: start,
            charCount: count
        )
    }
}
