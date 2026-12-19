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
    @Published var alertMessage: String?
    @Published var searchResults: [PDFSelection] = []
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
        guard let document, !query.isEmpty else {
            searchResults = []
            return
        }
        searchResults = document.findString(query, withOptions: [.caseInsensitive])
    }

    func go(to selection: PDFSelection) {
        pdfView?.setCurrentSelection(selection, animate: true)
        pdfView?.go(to: selection)
    }

    func selectAnnotationTool(_ tool: AnnotationTool) {
        if tool.isMarkup {
            applyMarkup(tool)
        } else {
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
        guard let pdfView, let page = pdfView.currentPage, !text.isEmpty else { return }
        let point = pdfView.convert(viewPoint, to: page)
        if isNote {
            PDFAnnotationService.addNote(at: point, page: page, text: text)
        } else {
            PDFAnnotationService.addFreeText(at: point, page: page, text: text, color: annotationColor)
        }
        save()
    }

    func addInk(viewStrokes: [[CGPoint]]) {
        guard let pdfView, let page = pdfView.currentPage else { return }
        let strokes = viewStrokes.map { stroke in
            stroke.map { pdfView.convert($0, to: page) }
        }
        if PDFAnnotationService.addInk(strokes: strokes, page: page, color: annotationColor, lineWidth: 2) != nil {
            save()
        }
    }

    func addShape(tool: AnnotationTool, start: CGPoint, end: CGPoint) {
        guard let pdfView, let page = pdfView.currentPage else { return }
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
            PDFAnnotationService.addShape(type: .square, rect: rect, page: page, color: annotationColor, lineWidth: 2)
        case .ellipse:
            PDFAnnotationService.addShape(type: .circle, rect: rect, page: page, color: annotationColor, lineWidth: 2)
        case .line:
            PDFAnnotationService.addLine(from: first, to: second, page: page, color: annotationColor, lineWidth: 2)
        default:
            return
        }
        save()
    }

    func addSignature(viewStrokes: [[CGPoint]], at viewPoint: CGPoint) {
        guard let pdfView, let page = pdfView.currentPage else { return }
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
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(title).txt")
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
        isOCRRunning = true
        let image = page.thumbnail(of: CGSize(width: 1600, height: 2000), for: .mediaBox)
        guard let cgImage = image.cgImage else {
            isOCRRunning = false
            alertMessage = "无法渲染当前页面。"
            return
        }
        Task {
            do {
                let text = try await OCRService.recognizeText(in: cgImage)
                self.ocrText = text.isEmpty ? "没有识别到文字。" : text
                self.showOCRResult = true
            } catch {
                self.alertMessage = "OCR 失败：\(error.localizedDescription)"
            }
            self.isOCRRunning = false
        }
    }

    func convert(format: ConversionService.Format) {
        guard let document else { return }
        isConverting = true
        let title = self.title
        Task {
            do {
                let output = try await ConversionService.convert(document: document, title: title, format: format)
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
        pageRevision += 1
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
