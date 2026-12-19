import PDFKit
import SwiftUI
import UIKit

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    @ObservedObject var model: PDFViewerModel

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .systemBackground
        model.pdfView = view
        // Toggling night mode swaps the SwiftUI branch and recreates this view;
        // restore the page the reader was on.
        if model.currentPageIndex > 0, let page = document.page(at: model.currentPageIndex) {
            view.go(to: page)
        }
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
        // Night mode inverts at the SwiftUI layer, so keep the PDFView background
        // white in night mode (it inverts to black) and normal otherwise.
        uiView.backgroundColor = model.isNightMode ? .white : .systemBackground
    }

    final class Coordinator {}
}

struct AnnotationLayer: View {
    @ObservedObject var model: PDFViewerModel
    let onTap: (CGPoint) -> Void

    @State private var stroke: [CGPoint] = []
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
            preview
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if model.annotationTool == .ink {
                        stroke.append(value.location)
                    } else if isShapeTool {
                        if dragStart == nil {
                            dragStart = value.startLocation
                        }
                        dragCurrent = value.location
                    }
                }
                .onEnded { value in
                    let tool = model.annotationTool
                    switch tool {
                    case .ink:
                        if stroke.count >= 2 {
                            model.addInk(viewStrokes: [stroke])
                        }
                        stroke = []
                    case .rectangle, .ellipse, .line:
                        if let start = dragStart {
                            model.addShape(tool: tool, start: start, end: value.location)
                        }
                        dragStart = nil
                        dragCurrent = nil
                    case .note, .freeText, .signature:
                        let distance = hypot(value.translation.width, value.translation.height)
                        if distance < 10 {
                            onTap(value.location)
                        }
                    case .eraser:
                        let distance = hypot(value.translation.width, value.translation.height)
                        if distance < 12 {
                            model.deleteAnnotation(atViewPoint: value.location)
                        }
                    default:
                        break
                    }
                }
        )
    }

    private var isShapeTool: Bool {
        model.annotationTool == .rectangle || model.annotationTool == .ellipse || model.annotationTool == .line
    }

    @ViewBuilder
    private var preview: some View {
        if model.annotationTool == .ink, stroke.count >= 2 {
            Path { path in
                path.move(to: stroke[0])
                for point in stroke.dropFirst() {
                    path.addLine(to: point)
                }
            }
            .stroke(Color(uiColor: model.annotationColor), lineWidth: model.annotationLineWidth)
        } else if isShapeTool, let start = dragStart, let current = dragCurrent {
            Path { path in
                let rect = CGRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                )
                switch model.annotationTool {
                case .line:
                    path.move(to: start)
                    path.addLine(to: current)
                case .ellipse:
                    path.addEllipse(in: rect)
                default:
                    path.addRect(rect)
                }
            }
            .stroke(Color(uiColor: model.annotationColor), lineWidth: model.annotationLineWidth)
        }
    }
}

struct PDFViewerView: View {
    @StateObject private var model: PDFViewerModel
    let isModal: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var showTextInput = false
    @State private var textInput = ""
    @State private var textPoint: CGPoint?
    @State private var textIsNote = false
    @State private var showSignaturePad = false
    @State private var signaturePoint: CGPoint?
    @State private var showClearConfirm = false
    @State private var passwordInput = ""

    init(url: URL, isModal: Bool = false, remoteUploadHandler: RemoteDocumentUploadHandler? = nil) {
        _model = StateObject(wrappedValue: PDFViewerModel(url: url, remoteUploadHandler: remoteUploadHandler))
        self.isModal = isModal
    }

    var body: some View {
        Group {
            if let document = model.document, !model.isLocked {
                ZStack {
                    if model.isNightMode {
                        Color.black.ignoresSafeArea()
                    }
                    pdfContent(document)
                    if model.annotationTool.isPageTool {
                        AnnotationLayer(model: model) { point in
                            handleTap(point)
                        }
                    }
                }
                .navigationTitle(model.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                        if model.annotationTool != .select {
                            annotationStatusBar
                        }
                        bottomBar
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged)) { _ in
                    model.syncCurrentPage()
                }
                .sheet(isPresented: $model.showSearch) { SearchSheet(model: model) }
                .sheet(isPresented: $model.showOutline) { OutlineSheet(model: model) }
                .sheet(isPresented: $model.showBookmarks) { BookmarksSheet(model: model) }
                .sheet(isPresented: $model.showPageManager) { PageManagerView(model: model) }
                .sheet(isPresented: $model.showEncryption) { EncryptionSheet(model: model) }
                .sheet(isPresented: $model.showShareSheet) { ActivityView(items: model.shareItems) }
                .sheet(isPresented: $model.showOCRResult) { OCRResultView(text: model.ocrText) }
                .sheet(isPresented: $model.showTextEditor) { TextEditSheet(model: model) }
                .sheet(isPresented: $showSignaturePad) {
                    SignaturePadView { strokes in
                        if let point = signaturePoint {
                            model.addSignature(viewStrokes: strokes, at: point)
                        }
                        signaturePoint = nil
                        model.annotationTool = .select
                    }
                }
                .alert("输入文字", isPresented: $showTextInput) {
                    TextField("文字", text: $textInput)
                    Button("取消", role: .cancel) {
                        textInput = ""
                        textPoint = nil
                    }
                    Button("确定") {
                        addText()
                    }
                }
                .confirmationDialog("清除当前页的所有注释？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                    Button("清除", role: .destructive) {
                        model.clearAnnotationsOnCurrentPage()
                    }
                    Button("取消", role: .cancel) {}
                }
            } else if model.isLocked {
                lockedView
            } else {
                ProgressView()
            }
        }
        .alert("提示", isPresented: alertBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
        .onDisappear {
            // Leaving the reader with edited form values should not lose them.
            model.saveFormIfChanged()
        }
    }

    /// Night mode inverts at the SwiftUI layer; `compositingFilter` is ignored on iOS.
    @ViewBuilder
    private func pdfContent(_ document: PDFDocument) -> some View {
        if model.isNightMode {
            PDFKitView(document: document, model: model)
                .colorInvert()
        } else {
            PDFKitView(document: document, model: model)
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { model.alertMessage != nil },
            set: { newValue in
                if !newValue {
                    model.alertMessage = nil
                }
            }
        )
    }

    private var lockedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.doc")
                .font(.system(size: 44))
            Text("该 PDF 已加密")
                .font(.headline)
            SecureField("密码", text: $passwordInput)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
            if let error = model.passwordError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button("解锁") {
                model.unlock(passwordInput)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isModal {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isModal {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                ForEach(AnnotationTool.allCases) { tool in
                    Button {
                        model.selectAnnotationTool(tool)
                    } label: {
                        Label(tool.title, systemImage: tool.systemImage)
                    }
                }
            } label: {
                Label("注释", systemImage: "pencil.tip.crop.circle")
            }

            Menu {
                Button { model.showOutline = true } label: { Label("目录", systemImage: "list.bullet.indent") }
                Button { model.showBookmarks = true } label: { Label("书签", systemImage: "bookmark") }
                Button { model.showSearch = true } label: { Label("搜索", systemImage: "magnifyingglass") }
                Button { model.showPageManager = true } label: { Label("页面管理", systemImage: "square.grid.2x2") }
                Divider()
                Button { model.isNightMode.toggle() } label: {
                    Label(model.isNightMode ? "日间模式" : "夜间模式", systemImage: model.isNightMode ? "sun.max" : "moon")
                }
                Button { model.sharePDF() } label: { Label("分享 PDF", systemImage: "square.and.arrow.up") }
                Button { model.exportText() } label: { Label("导出文本", systemImage: "doc.text") }
                Button { model.exportCurrentPageImage() } label: { Label("导出当前页图片", systemImage: "photo") }
                Button { model.printDocument() } label: { Label("打印", systemImage: "printer") }
                Divider()
                Button { model.runOCR() } label: { Label("OCR 当前页", systemImage: "text.viewfinder") }
                Button { model.loadTextRuns() } label: { Label("文本编辑", systemImage: "text.cursor") }
                Button { model.convert(format: .word) } label: { Label("转换为 Word", systemImage: "doc.richtext") }
                Button { model.convert(format: .excel) } label: { Label("转换为 Excel", systemImage: "tablecells") }
                if model.hasFormFields {
                    Button { model.saveForm() } label: { Label("保存表单", systemImage: "square.and.arrow.down") }
                }
                if model.canUploadToRemote {
                    Button {
                        Task { await model.uploadToRemote() }
                    } label: {
                        Label("上传覆盖到 WebDAV", systemImage: "arrow.up.to.line")
                    }
                    .disabled(model.isUploadingToRemote)
                }
                Divider()
                Button { model.showEncryption = true } label: { Label("密码与加密", systemImage: "lock") }
                Button(role: .destructive) { showClearConfirm = true } label: {
                    Label("清除当前页注释", systemImage: "eraser")
                }
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
        }
    }

    /// Floating status bar shown while a page annotation tool is active, so the
    /// reader can always switch presets and get back to scrolling in one tap.
    private var annotationStatusBar: some View {
        HStack(spacing: 10) {
            Label(model.annotationTool.title, systemImage: model.annotationTool.systemImage)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.annotationTool != .eraser {
                HStack(spacing: 6) {
                    ForEach(AnnotationPalette.colors) { preset in
                        Button {
                            model.annotationColor = preset.color
                        } label: {
                            Circle()
                                .fill(Color(uiColor: preset.color))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle().stroke(
                                        model.annotationColor.isEqual(preset.color) ? Color.primary : Color.secondary.opacity(0.35),
                                        lineWidth: model.annotationColor.isEqual(preset.color) ? 2 : 1
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                    }
                }
            }
            if model.annotationTool.supportsLineWidth {
                Menu {
                    ForEach(AnnotationPalette.lineWidths, id: \.self) { width in
                        Button {
                            model.annotationLineWidth = width
                        } label: {
                            if abs(model.annotationLineWidth - width) < 0.01 {
                                Label(widthLabel(width), systemImage: "checkmark")
                            } else {
                                Text(widthLabel(width))
                            }
                        }
                    }
                } label: {
                    Label(widthLabel(model.annotationLineWidth), systemImage: "lineweight")
                        .font(.footnote)
                }
            }
            Button("完成") {
                model.annotationTool = .select
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func widthLabel(_ width: CGFloat) -> String {
        String(format: "%.1f pt", width)
    }

    private var bottomBar: some View {
        HStack(spacing: 18) {
            Button {
                model.goToPreviousPage()
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(model.currentPageIndex <= 0)

            Text("\(model.currentPageIndex + 1) / \(max(model.pageCount, 1))")
                .font(.footnote.monospacedDigit())

            Button {
                model.goToNextPage()
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(model.currentPageIndex >= model.pageCount - 1)

            Spacer()

            if model.isOCRRunning || model.isConverting || model.isUploadingToRemote {
                ProgressView()
            }

            Button {
                model.toggleBookmark()
            } label: {
                Image(systemName: model.isBookmarked ? "bookmark.fill" : "bookmark")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func handleTap(_ point: CGPoint) {
        switch model.annotationTool {
        case .note:
            textIsNote = true
            textPoint = point
            textInput = ""
            showTextInput = true
        case .freeText:
            textIsNote = false
            textPoint = point
            textInput = ""
            showTextInput = true
        case .signature:
            signaturePoint = point
            showSignaturePad = true
        default:
            break
        }
    }

    private func addText() {
        guard let point = textPoint else { return }
        model.addTextAnnotation(viewPoint: point, text: textInput, isNote: textIsNote)
        textInput = ""
        textPoint = nil
        model.annotationTool = .select
    }
}
