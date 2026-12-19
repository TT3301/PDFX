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

enum TextEditMode: String, CaseIterable, Identifiable {
    case replace
    case fit
    case reflow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .replace: return "仅替换文本"
        case .fit: return "自动缩小字号"
        case .reflow: return "自动重排（实验性）"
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
    /// PDFium's C API is not thread-safe, so every entry point shares one lock.
    private nonisolated(unsafe) static let pdfiumLock = NSLock()
    private static let initializeLibrary: Void = {
        FPDF_InitLibrary()
    }()

    /// `FPDF_LoadMemDocument` keeps referencing the caller's buffer for the
    /// document's lifetime, so the bytes must live in an owned allocation
    /// instead of a temporary `withUnsafeBytes` pointer.
    private let dataBuffer: UnsafeMutableRawPointer
    private let document: FPDF_DOCUMENT

    init(data: Data, password: String?) throws {
        guard !data.isEmpty else { throw PDFiumError.loadFailed }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: data.count,
            alignment: MemoryLayout<UInt8>.alignment
        )
        data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: data.count)

        Self.pdfiumLock.lock()
        _ = Self.initializeLibrary
        let loaded: FPDF_DOCUMENT?
        if let password, !password.isEmpty {
            loaded = password.withCString { pointer in
                FPDF_LoadMemDocument(buffer, Int32(data.count), pointer)
            }
        } else {
            loaded = FPDF_LoadMemDocument(buffer, Int32(data.count), nil)
        }
        Self.pdfiumLock.unlock()

        guard let loaded else {
            buffer.deallocate()
            throw PDFiumError.loadFailed
        }
        dataBuffer = buffer
        document = loaded
    }

    deinit {
        Self.pdfiumLock.lock()
        FPDF_CloseDocument(document)
        Self.pdfiumLock.unlock()
        dataBuffer.deallocate()
    }

    func runs() throws -> [PDFTextRun] {
        Self.pdfiumLock.lock()
        defer { Self.pdfiumLock.unlock() }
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

    func replaceText(in run: PDFTextRun, with newText: String, mode: TextEditMode = .fit) throws -> Data {
        Self.pdfiumLock.lock()
        defer { Self.pdfiumLock.unlock() }
        guard !newText.isEmpty else { throw PDFiumError.emptyText }
        guard let page = FPDF_LoadPage(document, Int32(run.pageIndex)) else {
            throw PDFiumError.pageLoadFailed
        }
        defer { FPDF_ClosePage(page) }
        guard let textPage = FPDFText_LoadPage(page) else {
            throw PDFiumError.textPageLoadFailed
        }
        var textPageIsOpen = true
        defer {
            if textPageIsOpen {
                FPDFText_ClosePage(textPage)
            }
        }
        guard let object = FPDFText_GetTextObject(textPage, Int32(run.charStart)) else {
            throw PDFiumError.objectNotFound
        }

        var originalLeft: Float = 0
        var originalBottom: Float = 0
        var originalRight: Float = 0
        var originalTop: Float = 0
        let hasOriginalBounds = FPDFPageObj_GetBounds(object, &originalLeft, &originalBottom, &originalRight, &originalTop) != 0
        let originalWidth = originalRight - originalLeft

        // Experimental reflow: wrap the edited text at the original width, shift
        // objects below the run downward, and create continuation text objects.
        if mode == .reflow, hasOriginalBounds, originalWidth > 0,
           let font = FPDFTextObj_GetFont(object) {
            var fontSize: Float = 0
            if FPDFTextObj_GetFontSize(object, &fontSize) != 0, fontSize > 0 {
                var matrix = FS_MATRIX()
                if FPDFPageObj_GetMatrix(object, &matrix) != 0,
                   let lines = wrapText(newText, maxWidth: originalWidth, document: document, font: font, fontSize: fontSize, matrix: matrix),
                   lines.count > 1 {
                    let lineHeight = max(fontSize * 1.2, originalTop - originalBottom)
                    let extraLines = Float(lines.count - 1)
                    let shift = extraLines * lineHeight
                    if originalBottom - shift >= 0 {
                        var red: UInt32 = 0
                        var green: UInt32 = 0
                        var blue: UInt32 = 0
                        var alpha: UInt32 = 255
                        _ = FPDFPageObj_GetFillColor(object, &red, &green, &blue, &alpha)

                        var created: [FPDF_PAGEOBJECT] = []
                        var creationOK = true
                        for (index, line) in lines.dropFirst().enumerated() {
                            guard let newObject = FPDFPageObj_CreateTextObj(document, font, fontSize),
                                  setText(newObject, line) else {
                                creationOK = false
                                break
                            }
                            _ = FPDFPageObj_SetFillColor(newObject, red, green, blue, alpha)
                            var newMatrix = matrix
                            newMatrix.f -= Float(index + 1) * lineHeight
                            if FPDFPageObj_SetMatrix(newObject, &newMatrix) == 0 {
                                FPDFPageObj_Destroy(newObject)
                                creationOK = false
                                break
                            }
                            created.append(newObject)
                        }

                        if creationOK, setText(object, lines[0]) {
                            shiftObjectsBelow(
                                page: page,
                                excluding: object,
                                originalLeft: originalLeft,
                                originalRight: originalRight,
                                originalBottom: originalBottom,
                                delta: -shift
                            )
                            for newObject in created {
                                FPDFPage_InsertObject(page, newObject)
                            }
                            FPDFText_ClosePage(textPage)
                            textPageIsOpen = false
                            guard FPDFPage_GenerateContent(page) != 0 else {
                                throw PDFiumError.saveFailed
                            }
                            return try saveToData()
                        }
                        for newObject in created {
                            FPDFPageObj_Destroy(newObject)
                        }
                    }
                }
            }
        }

        guard setText(object, newText) else {
            throw PDFiumError.setTextFailed
        }

        if mode == .fit || mode == .reflow, hasOriginalBounds, originalWidth > 0 {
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
        textPageIsOpen = false
        guard FPDFPage_GenerateContent(page) != 0 else {
            throw PDFiumError.saveFailed
        }
        return try saveToData()
    }

    private func saveToData() throws -> Data {
        var outputData: UnsafeMutablePointer<UInt8>?
        var outputSize = 0
        let saved = pdfx_save_to_memory(document, &outputData, &outputSize)
        guard saved != 0, let outputData else { throw PDFiumError.saveFailed }
        defer { pdfx_free_memory(outputData) }
        return Data(bytes: outputData, count: outputSize)
    }

    private func setText(_ object: FPDF_PAGEOBJECT, _ text: String) -> Bool {
        var utf16 = Array(text.utf16)
        utf16.append(0)
        return utf16.withUnsafeBufferPointer { buffer in
            FPDFText_SetText(object, buffer.baseAddress) != 0
        }
    }

    private func textWidth(_ text: String, document: FPDF_DOCUMENT, font: FPDF_FONT, fontSize: Float, matrix: FS_MATRIX) -> Float? {
        guard let temporary = FPDFPageObj_CreateTextObj(document, font, fontSize) else { return nil }
        defer { FPDFPageObj_Destroy(temporary) }
        guard setText(temporary, text) else { return nil }
        var temporaryMatrix = matrix
        guard FPDFPageObj_SetMatrix(temporary, &temporaryMatrix) != 0 else { return nil }
        var left: Float = 0
        var bottom: Float = 0
        var right: Float = 0
        var top: Float = 0
        guard FPDFPageObj_GetBounds(temporary, &left, &bottom, &right, &top) != 0 else { return nil }
        return right - left
    }

    private func wrapText(_ text: String, maxWidth: Float, document: FPDF_DOCUMENT, font: FPDF_FONT, fontSize: Float, matrix: FS_MATRIX) -> [String]? {
        guard text.count <= 2000 else { return nil }
        var lines: [String] = []
        var current = ""
        for character in text {
            if character == "\n" {
                if !current.isEmpty {
                    lines.append(current)
                    current = ""
                }
                continue
            }
            let candidate = current + String(character)
            guard let width = textWidth(candidate, document: document, font: font, fontSize: fontSize, matrix: matrix) else {
                return nil
            }
            if width > maxWidth, !current.isEmpty {
                lines.append(current)
                current = String(character)
            } else {
                current = candidate
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines.isEmpty ? nil : lines
    }

    private func shiftObjectsBelow(page: FPDF_PAGE, excluding object: FPDF_PAGEOBJECT, originalLeft: Float, originalRight: Float, originalBottom: Float, delta: Float) {
        let count = FPDFPage_CountObjects(page)
        for index in 0..<count {
            guard let candidate = FPDFPage_GetObject(page, index), candidate != object else { continue }
            var left: Float = 0
            var bottom: Float = 0
            var right: Float = 0
            var top: Float = 0
            guard FPDFPageObj_GetBounds(candidate, &left, &bottom, &right, &top) != 0 else { continue }
            guard top <= originalBottom + 1, right > originalLeft, left < originalRight else { continue }
            FPDFPageObj_Transform(candidate, 1, 0, 0, 1, 0, Double(delta))
        }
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
