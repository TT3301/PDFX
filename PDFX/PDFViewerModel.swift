import Combine
import PDFKit
import SwiftUI
import UIKit

struct OutlineItem: Identifiable {
    let id = UUID()
    let label: String
    let pageIndex: Int
    let depth: Int
}

/// Uploads the current cached document bytes back to the remote WebDAV href.
typealias RemoteDocumentUploadHandler = @MainActor (Data) async throws -> Void

@MainActor
final class PDFViewerModel: ObservableObject {
    let url: URL
    let remoteUploadHandler: RemoteDocumentUploadHandler?

    @Published var document: PDFDocument?
    @Published var isLocked = false
    @Published var passwordError: String?
    @Published var currentPageIndex = 0
    @Published var pageCount = 0
    @Published var bookmarks: [Int] = []
    @Published var isNightMode = false
    @Published var annotationTool: AnnotationTool = .select
    @Published var annotationColor: UIColor = .systemYellow
    @Published var annotationLineWidth: CGFloat = 2.5
    @Published var alertMessage: String?
    @Published var searchResults: [PDFSelection] = []
    @Published var isSearching = false
    @Published var showSearch = false
    @Published var showOutline = false
    @Published var showBookmarks = false
    @Published var showPageManager = false
    @Published var showEncryption = false
    @Published var showShareSheet = false
    @Published var shareItems: [Any] = []
    @Published var outlineItems: [OutlineItem] = []
    @Published var ocrText = ""
    @Published var showOCRResult = false
    @Published var isOCRRunning = false
    @Published var isConverting = false
    @Published var pageRevision = 0
    @Published var textRuns: [PDFTextRun] = []
    @Published var showTextEditor = false
    @Published var isUploadingToRemote = false
    @Published private(set) var hasFormFields = false

    weak var pdfView: PDFView?

    private var documentPassword: String?
    private var isEncryptedDocument = false
    private var formBaseline: [String: String] = [:]
    private var searchTask: Task<[SearchHit], Never>?
    private var searchGeneration = 0

    init(url: URL, remoteUploadHandler: RemoteDocumentUploadHandler? = nil) {
        self.url = url
        self.remoteUploadHandler = remoteUploadHandler
        load()
    }

    var title: String {
        url.deletingPathExtension().lastPathComponent
    }

    var isBookmarked: Bool {
        bookmarks.contains(currentPageIndex)
    }

    private func load() {
        guard let document = PDFDocument(url: url) else {
            alertMessage = "无法打开该 PDF。"
            return
        }
        self.document = document
        pageCount = document.pageCount
        isLocked = document.isLocked
        bookmarks = BookmarkStore.bookmarks(for: url)
        if !document.isLocked {
            finishLoading(document)
        }
    }

    private func finishLoading(_ document: PDFDocument) {
        isLocked = false
        pageCount = document.pageCount
        outlineItems = buildOutline(document)
        formBaseline = Self.formSnapshot(for: document)
        hasFormFields = !formBaseline.isEmpty
        // WebDAV cache files live outside the library and must not pollute recents.
        if remoteUploadHandler == nil {
            RecentStore.mark(url)
        }
    }

    func unlock(_ password: String) {
        guard let document else { return }
        if document.unlock(withPassword: password) {
            documentPassword = password
            isEncryptedDocument = true
            passwordError = nil
            finishLoading(document)
        } else {
            passwordError = "密码不正确。"
        }
    }

    func syncCurrentPage() {
        guard let pdfView, let page = pdfView.currentPage, let document else { return }
        let index = document.index(for: page)
        if index >= 0 && index < document.pageCount {
            currentPageIndex = index
        }
    }

    func goToPage(_ index: Int) {
        guard let document, let page = document.page(at: index) else { return }
        pdfView?.go(to: page)
        currentPageIndex = index
    }

    func goToPreviousPage() {
        goToPage(max(currentPageIndex - 1, 0))
    }

    func goToNextPage() {
        goToPage(min(currentPageIndex + 1, max(pageCount - 1, 0)))
    }

    func toggleBookmark() {
        bookmarks = BookmarkStore.toggle(page: currentPageIndex, for: url)
    }

    func removeBookmark(_ page: Int) {
        bookmarks = BookmarkStore.remove(page: page, for: url)
    }

    private func buildOutline(_ document: PDFDocument) -> [OutlineItem] {
        var items: [OutlineItem] = []
        if let root = document.outlineRoot {
            walkOutline(root, document: document, depth: 0, items: &items)
        }
        return items
    }

    private func walkOutline(_ outline: PDFOutline, document: PDFDocument, depth: Int, items: inout [OutlineItem]) {
        for index in 0..<outline.numberOfChildren {
            guard let child = outline.child(at: index) else { continue }
            var destination = child.destination
            if destination == nil, let action = child.action as? PDFActionGoTo {
                destination = action.destination
            }
            if let page = destination?.page {
                let pageIndex = document.index(for: page)
                if pageIndex >= 0 && pageIndex < document.pageCount {
                    items.append(OutlineItem(
                        label: child.label ?? "未命名章节",
                        pageIndex: pageIndex,
                        depth: depth
                    ))
                }
            }
            walkOutline(child, document: document, depth: depth + 1, items: &items)
        }
    }

    func performSearch(_ query: String) {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.document != nil, !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        let generation = searchGeneration
        let url = self.url
        let password = isEncryptedDocument ? documentPassword : nil
        searchResults = []
        isSearching = true
        // Searching a large PDF must not block the main thread, so run it on a
        // private PDFDocument and map the hits back to the live document.
        let task = Task.detached(priority: .userInitiated) { () -> [SearchHit] in
            guard let background = PDFDocument(url: url) else { return [] }
            if background.isLocked {
                guard let password, background.unlock(withPassword: password) else { return [] }
            }
            if Task.isCancelled { return [] }
            let found = background.findString(trimmed, withOptions: [.caseInsensitive])
            var hits: [SearchHit] = []
            for selection in found {
                if Task.isCancelled { return [] }
                guard let page = selection.pages.first else { continue }
                let pageIndex = background.index(for: page)
                guard pageIndex >= 0 else { continue }
                let range = selection.range(at: 0, on: page)
                guard range.location != NSNotFound else { continue }
                hits.append(SearchHit(pageIndex: pageIndex, range: range))
            }
            return hits
        }
        searchTask = task
        Task { [weak self] in
            let hits = await task.value
            guard let self, self.searchGeneration == generation else { return }
            guard let current = self.document else {
                self.searchResults = []
                self.isSearching = false
                return
            }
            self.searchResults = hits.compactMap { hit in
                guard hit.pageIndex >= 0, hit.pageIndex < current.pageCount,
                      let page = current.page(at: hit.pageIndex) else { return nil }
                return page.selection(for: hit.range)
            }
            self.isSearching = false
        }
    }

    func go(to selection: PDFSelection) {
        pdfView?.setCurrentSelection(selection, animate: true)
        pdfView?.go(to: selection)
    }

    func selectAnnotationTool(_ tool: AnnotationTool) {
        if tool.isMarkup {
            // Markup is applied to the current text selection right away and
            // always starts from the highlighter yellow preset.
            annotationColor = .systemYellow
            applyMarkup(tool)
        } else if tool == .select {
            annotationTool = .select
        } else {
            if annotationTool != tool {
                annotationColor = tool.defaultColor
                annotationLineWidth = tool.defaultLineWidth
            }
            annotationTool = tool
        }
    }

    func applyMarkup(_ tool: AnnotationTool) {
        guard let selection = pdfView?.currentSelection else {
            alertMessage = "请先在 PDF 中选择文字。"
            return
        }
        let type: PDFAnnotationSubtype
        switch tool {
        case .highlight: type = .highlight
        case .underline: type = .underline
        case .strikeOut: type = .strikeOut
        default: return
        }
        let count = PDFAnnotationService.addMarkup(type: type, selection: selection, color: annotationColor)
        if count > 0 {
            pdfView?.clearSelection()
            annotationTool = .select
            save()
        } else {
            alertMessage = "所选内容无法添加注释。"
        }
    }

    @discardableResult
    func save() -> Bool {
        guard let document else { return false }
        do {
            try PDFDocumentStore.save(
                document,
                to: url,
                password: isEncryptedDocument ? documentPassword : nil
            )
            pdfView?.setNeedsDisplay()
            return true
        } catch {
            alertMessage = "保存失败：\(error.localizedDescription)"
            return false
        }
    }

    /// Annotation subtypes the user creates; links and form widgets are document
    /// structure and must survive "clear annotations".
    private static let removableAnnotationTypes: Set<String> = [
        "Highlight", "Underline", "StrikeOut", "Text", "FreeText",
        "Ink", "Square", "Circle", "Line", "Stamp"
    ]

    func clearAnnotationsOnCurrentPage() {
        guard let page = pdfView?.currentPage ?? document?.page(at: currentPageIndex) else { return }
        for annotation in page.annotations {
            guard let type = annotation.type, Self.removableAnnotationTypes.contains(type) else { continue }
            page.removeAnnotation(annotation)
        }
        save()
        pageRevision += 1
    }

    func addTextAnnotation(viewPoint: CGPoint, text: String, isNote: Bool) {
        guard let pdfView, !text.isEmpty, let page = pdfView.page(for: viewPoint, nearest: true) else { return }
        let point = pdfView.convert(viewPoint, to: page)
        if isNote {
            PDFAnnotationService.addNote(at: point, page: page, text: text)
        } else {
            PDFAnnotationService.addFreeText(at: point, page: page, text: text, color: annotationColor)
        }
        save()
        pageRevision += 1
    }

    func addInk(viewStrokes: [[CGPoint]]) {
        guard let pdfView, let first = viewStrokes.first?.first,
              let page = pdfView.page(for: first, nearest: true) else { return }
        let strokes = viewStrokes.map { stroke in
            stroke.map { pdfView.convert($0, to: page) }
        }
        if PDFAnnotationService.addInk(strokes: strokes, page: page, color: annotationColor, lineWidth: annotationLineWidth) != nil {
            save()
            pageRevision += 1
        }
    }

    func addShape(tool: AnnotationTool, start: CGPoint, end: CGPoint) {
        guard let pdfView, let page = pdfView.page(for: start, nearest: true) else { return }
        let first = pdfView.convert(start, to: page)
        let second = pdfView.convert(end, to: page)
        let rect = CGRect(
            x: min(first.x, second.x),
            y: min(first.y, second.y),
            width: abs(first.x - second.x),
            height: abs(first.y - second.y)
        )
        switch tool {
        case .rectangle:
            PDFAnnotationService.addShape(type: .square, rect: rect, page: page, color: annotationColor, lineWidth: annotationLineWidth)
        case .ellipse:
            PDFAnnotationService.addShape(type: .circle, rect: rect, page: page, color: annotationColor, lineWidth: annotationLineWidth)
        case .line:
            PDFAnnotationService.addLine(from: first, to: second, page: page, color: annotationColor, lineWidth: annotationLineWidth)
        default:
            return
        }
        save()
        pageRevision += 1
    }

    /// Removes a single user annotation under the tap. Links and form widgets
    /// are document structure and stay untouched.
    func deleteAnnotation(atViewPoint viewPoint: CGPoint) {
        guard let pdfView, let page = pdfView.page(for: viewPoint, nearest: true) else { return }
        let point = pdfView.convert(viewPoint, to: page)
        guard let annotation = page.annotation(at: point),
              let type = annotation.type,
              Self.removableAnnotationTypes.contains(type) else { return }
        page.removeAnnotation(annotation)
        save()
        pageRevision += 1
    }

    func addSignature(viewStrokes: [[CGPoint]], at viewPoint: CGPoint) {
        guard let pdfView, let page = pdfView.page(for: viewPoint, nearest: true) else { return }
        let origin = pdfView.convert(viewPoint, to: page)
        let allPoints = viewStrokes.flatMap { $0 }
        guard let first = allPoints.first else { return }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in allPoints {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let width = max(maxX - minX, 1)
        let height = max(maxY - minY, 1)
        let scale = min(180 / width, 60 / height)
        let pageStrokes = viewStrokes.map { stroke in
            stroke.map { point in
                CGPoint(
                    x: origin.x + (point.x - minX) * scale,
                    y: origin.y + (maxY - point.y) * scale
                )
            }
        }
        if PDFAnnotationService.addInk(strokes: pageStrokes, page: page, color: .black, lineWidth: 2) != nil {
            save()
            pageRevision += 1
        }
    }

    @discardableResult
    func encrypt(password: String) -> Bool {
        guard !password.isEmpty else {
            alertMessage = "密码不能为空。"
            return false
        }
        documentPassword = password
        isEncryptedDocument = true
        return save()
    }

    @discardableResult
    func removeEncryption() -> Bool {
        documentPassword = nil
        isEncryptedDocument = false
        return save()
    }

    func sharePDF() {
        shareItems = [url]
        showShareSheet = true
    }

    func exportText() {
        guard let text = document?.string, !text.isEmpty else {
            alertMessage = "没有可导出的文本。"
            return
        }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(ConversionService.safeFileName(title)).txt")
        do {
            try text.write(to: output, atomically: true, encoding: .utf8)
            shareItems = [output]
            showShareSheet = true
        } catch {
            alertMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func exportCurrentPageImage() {
        guard let page = pdfView?.currentPage ?? document?.page(at: currentPageIndex) else { return }
        let bounds = page.bounds(for: .mediaBox)
        let size = CGSize(
            width: min(max(bounds.width * 2, 600), 2000),
            height: min(max(bounds.height * 2, 800), 2800)
        )
        let image = page.thumbnail(of: size, for: .mediaBox)
        shareItems = [image]
        showShareSheet = true
    }

    func printDocument() {
        guard let data = document?.dataRepresentation() else { return }
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = data
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            controller.present(from: window.bounds, in: window, animated: true, completionHandler: nil)
        }
    }

    func runOCR() {
        guard let page = pdfView?.currentPage ?? document?.page(at: currentPageIndex) else { return }
        let resolvedIndex = document?.index(for: page) ?? -1
        let totalPages = document?.pageCount ?? 0
        let pageIndex = (resolvedIndex >= 0 && resolvedIndex < totalPages) ? resolvedIndex : currentPageIndex
        let url = self.url
        let password = isEncryptedDocument ? documentPassword : nil
        isOCRRunning = true
        Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) { () throws -> String in
                    guard let background = PDFDocument(url: url) else { throw OCRServiceError.invalidImage }
                    if background.isLocked {
                        guard let password, background.unlock(withPassword: password) else {
                            throw OCRServiceError.invalidImage
                        }
                    }
                    guard let target = background.page(at: pageIndex) else { throw OCRServiceError.invalidImage }
                    let image = target.thumbnail(of: CGSize(width: 1600, height: 2000), for: .mediaBox)
                    guard let cgImage = image.cgImage else { throw OCRServiceError.invalidImage }
                    return try await OCRService.recognizeText(in: cgImage)
                }.value
                self.ocrText = text.isEmpty ? "没有识别到文字。" : text
                self.showOCRResult = true
            } catch {
                self.alertMessage = "OCR 失败：\(error.localizedDescription)"
            }
            self.isOCRRunning = false
        }
    }

    func convert(format: ConversionService.Format) {
        guard document != nil else { return }
        isConverting = true
        let url = self.url
        let password = isEncryptedDocument ? documentPassword : nil
        let title = self.title
        Task {
            do {
                let output = try await ConversionService.convert(url: url, password: password, title: title, format: format)
                self.shareItems = [output]
                self.showShareSheet = true
            } catch {
                self.alertMessage = "转换失败：\(error.localizedDescription)"
            }
            self.isConverting = false
        }
    }

    func refreshPages() {
        pageCount = document?.pageCount ?? 0
        currentPageIndex = min(currentPageIndex, max(pageCount - 1, 0))
        let validBookmarks = bookmarks.filter { $0 >= 0 && $0 < pageCount }
        if validBookmarks != bookmarks {
            bookmarks = validBookmarks
            BookmarkStore.replace(validBookmarks, for: url)
        }
        pageRevision += 1
    }

    /// Renders one page off the main thread; used by the lazy page manager grid.
    func thumbnailData(forPageAt index: Int, size: CGSize) async -> Data? {
        let url = self.url
        let password = isEncryptedDocument ? documentPassword : nil
        return await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let background = PDFDocument(url: url) else { return nil }
            if background.isLocked {
                guard let password, background.unlock(withPassword: password) else { return nil }
            }
            guard let page = background.page(at: index) else { return nil }
            return page.thumbnail(of: size, for: .mediaBox).pngData()
        }.value
    }

    func loadTextRuns() {
        do {
            let data = try Data(contentsOf: url)
            let textDocument = try PDFiumTextDocument(data: data, password: documentPassword)
            textRuns = try textDocument.runs()
            showTextEditor = true
        } catch {
            alertMessage = "文本编辑初始化失败：\(error.localizedDescription)"
        }
    }

    func replaceText(run: PDFTextRun, newText: String, mode: TextEditMode) {
        do {
            let data = try Data(contentsOf: url)
            let textDocument = try PDFiumTextDocument(data: data, password: documentPassword)
            let updated = try textDocument.replaceText(in: run, with: newText, mode: mode)

            if isEncryptedDocument, let password = documentPassword, !password.isEmpty {
                // PDFium emits an unencrypted copy; re-save through PDFKit with the
                // original password so text edits never drop encryption.
                guard let updatedDocument = PDFDocument(data: updated) else {
                    alertMessage = "编辑后无法重新打开 PDF。"
                    return
                }
                try PDFDocumentStore.save(updatedDocument, to: url, password: password)
            } else {
                try updated.write(to: url, options: .atomic)
            }

            guard let reloaded = PDFDocument(url: url) else {
                alertMessage = "编辑后无法重新打开 PDF。"
                return
            }
            if reloaded.isLocked {
                if let password = documentPassword, reloaded.unlock(withPassword: password) {
                    document = reloaded
                    finishLoading(reloaded)
                } else {
                    document = reloaded
                    isLocked = true
                }
            } else {
                document = reloaded
                finishLoading(reloaded)
            }
            pageRevision += 1
            refreshTextRuns()
        } catch {
            alertMessage = "文本编辑失败：\(error.localizedDescription)"
        }
    }

    private func refreshTextRuns() {
        guard let data = try? Data(contentsOf: url),
              let textDocument = try? PDFiumTextDocument(data: data, password: documentPassword),
              let runs = try? textDocument.runs() else {
            return
        }
        textRuns = runs
    }

    // MARK: - WebDAV upload-back

    var canUploadToRemote: Bool {
        remoteUploadHandler != nil
    }

    func uploadToRemote() async {
        guard let remoteUploadHandler else { return }
        isUploadingToRemote = true
        defer { isUploadingToRemote = false }
        // Form values are only in memory until saved; flush them before upload.
        saveFormIfChanged()
        do {
            let data = try Data(contentsOf: url)
            try await remoteUploadHandler(data)
            alertMessage = "已上传覆盖到 WebDAV。"
        } catch {
            alertMessage = "上传失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Form fields

    /// Widget values keyed by a stable per-annotation identity.
    private static func formSnapshot(for document: PDFDocument?) -> [String: String] {
        guard let document else { return [:] }
        var snapshot: [String: String] = [:]
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations where annotation.type == "Widget" {
                let key = "\(pageIndex)|\(annotation.fieldName ?? "")|\(Int(annotation.bounds.minX.rounded()))|\(Int(annotation.bounds.minY.rounded()))"
                if annotation.widgetFieldType == .button {
                    snapshot[key] = String(annotation.buttonWidgetState.rawValue)
                } else {
                    snapshot[key] = annotation.widgetStringValue ?? annotation.contents ?? ""
                }
            }
        }
        return snapshot
    }

    func saveForm() {
        guard hasFormFields else { return }
        guard save() else { return }
        formBaseline = Self.formSnapshot(for: document)
        alertMessage = "表单已保存。"
    }

    /// Auto-save on exit only when widget values changed since the document opened.
    func saveFormIfChanged() {
        guard hasFormFields else { return }
        let current = Self.formSnapshot(for: document)
        guard current != formBaseline else { return }
        if save() {
            formBaseline = current
        }
    }
}

/// Background search hit mapped onto the live document by page index and range.
struct SearchHit: Sendable {
    let pageIndex: Int
    let range: NSRange
}
