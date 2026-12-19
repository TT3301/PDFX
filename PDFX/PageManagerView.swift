import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PageManagerView: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss

    @State private var selected: Set<Int> = []
    @State private var thumbnails: [Int: UIImage] = [:]
    @State private var loadedRevision = -1
    @State private var pageCount = 0
    @State private var showMergeImporter = false
    @State private var showSplitSheet = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        VStack(spacing: 6) {
                            if let image = thumbnails[index] {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 140)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(selected.contains(index) ? Color.accentColor : Color.clear, lineWidth: 3)
                                    )
                            } else {
                                ProgressView()
                                    .frame(height: 140)
                            }
                            Text("\(index + 1)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(6)
                        .background(selected.contains(index) ? Color.accentColor.opacity(0.12) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            toggle(index)
                        }
                        .task(id: model.pageRevision) {
                            await loadThumbnail(for: index)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("页面管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        model.refreshPages()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
            .onAppear {
                reload()
            }
            .onDisappear {
                model.refreshPages()
            }
            .fileImporter(isPresented: $showMergeImporter, allowedContentTypes: [.pdf]) { result in
                merge(result)
            }
            .sheet(isPresented: $showSplitSheet) {
                SplitSheet(pageCount: pageCount) { request in
                    split(request)
                }
            }
            .alert("提示", isPresented: errorBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { newValue in
                if !newValue {
                    errorMessage = nil
                }
            }
        )
    }

    private var bottomBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                toolButton("rotate.left", "左旋") { rotate(by: -90) }
                toolButton("rotate.right", "右旋") { rotate(by: 90) }
                toolButton("trash", "删除") { deleteSelected() }
                toolButton("plus.square.on.square", "复制") { duplicateSelected() }
                toolButton("arrow.up", "上移") { moveSelected(by: -1) }
                toolButton("arrow.down", "下移") { moveSelected(by: 1) }
                toolButton("plus.rectangle", "插页") { insertBlank() }
                toolButton("square.and.arrow.up", "提取") { extractSelected() }
                toolButton("doc.badge.plus", "合并") { showMergeImporter = true }
                toolButton("scissors", "拆分") { showSplitSheet = true }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }

    private func toolButton(_ systemImage: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(title)
                    .font(.caption2)
            }
            .frame(minWidth: 44)
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ index: Int) {
        if selected.contains(index) {
            selected.remove(index)
        } else {
            selected.insert(index)
        }
    }

    /// Thumbnails are rendered lazily per cell on a background task and cached
    /// per page revision; every mutation bumps the revision to invalidate them.
    @MainActor
    private func loadThumbnail(for index: Int) async {
        if loadedRevision != model.pageRevision {
            loadedRevision = model.pageRevision
            thumbnails = [:]
        }
        guard thumbnails[index] == nil else { return }
        guard let data = await model.thumbnailData(forPageAt: index, size: CGSize(width: 140, height: 180)),
              let image = UIImage(data: data) else { return }
        guard loadedRevision == model.pageRevision else { return }
        thumbnails[index] = image
    }

    private func reload() {
        guard let document = model.document else { return }
        model.refreshPages()
        pageCount = document.pageCount
        selected = selected.filter { $0 < document.pageCount }
    }

    private func targetIndexes() -> [Int] {
        if selected.isEmpty {
            return [min(model.currentPageIndex, max(pageCount - 1, 0))]
        }
        return Array(selected).sorted()
    }

    private func rotate(by degrees: Int) {
        guard let document = model.document else { return }
        for index in targetIndexes() {
            guard let page = document.page(at: index) else { continue }
            let rotation = (page.rotation + degrees + 360) % 360
            page.rotation = rotation
        }
        model.save()
        reload()
    }

    private func deleteSelected() {
        guard let document = model.document, !selected.isEmpty else {
            errorMessage = "请先选择页面。"
            return
        }
        guard selected.count < document.pageCount else {
            errorMessage = "至少保留一页。"
            return
        }
        for index in selected.sorted(by: >) {
            document.removePage(at: index)
        }
        selected.removeAll()
        model.save()
        reload()
    }

    private func duplicateSelected() {
        guard let document = model.document, !selected.isEmpty else {
            errorMessage = "请先选择页面。"
            return
        }
        for index in selected.sorted(by: >) {
            if let page = document.page(at: index), let copy = page.copy() as? PDFPage {
                document.insert(copy, at: index + 1)
            }
        }
        selected.removeAll()
        model.save()
        reload()
    }

    private func moveSelected(by offset: Int) {
        guard let document = model.document else { return }
        let indexes = targetIndexes()
        guard indexes.count == 1, let index = indexes.first else {
            errorMessage = "一次只能移动一页，请只选择一页。"
            return
        }
        let target = index + offset
        guard target >= 0, target < document.pageCount else { return }
        document.exchangePage(at: index, withPageAt: target)
        selected = [target]
        model.save()
        reload()
    }

    private func insertBlank() {
        guard let document = model.document else { return }
        let insertionIndex = min((selected.max() ?? model.currentPageIndex) + 1, document.pageCount)
        let blank = PDFPage()
        if let reference = document.page(at: max(insertionIndex - 1, 0)) {
            blank.setBounds(reference.bounds(for: .mediaBox), for: .mediaBox)
        }
        document.insert(blank, at: insertionIndex)
        selected = [insertionIndex]
        model.save()
        reload()
    }

    private func extractSelected() {
        guard let document = model.document else { return }
        let indexes = targetIndexes()
        let output = PDFDocument()
        for (offset, index) in indexes.enumerated() {
            if let page = document.page(at: index), let copy = page.copy() as? PDFPage {
                output.insert(copy, at: offset)
            }
        }
        let url = DocumentStore.uniqueURL(named: "\(model.title) 提取.pdf", in: outputDirectory)
        guard output.write(to: url) else {
            errorMessage = "提取页面失败。"
            return
        }
        DocumentStore.notifyChange()
        errorMessage = "已提取为：\(url.lastPathComponent)"
    }

    private func split(_ request: SplitSheet.SplitRequest) {
        guard let document = model.document else { return }
        let groups: [[Int]]
        switch request {
        case .every(let pagesPerFile):
            var chunks: [[Int]] = []
            var start = 0
            while start < document.pageCount {
                let end = min(start + pagesPerFile, document.pageCount)
                chunks.append(Array(start..<end))
                start = end
            }
            groups = chunks
        case .ranges(let ranges):
            groups = ranges
        }
        guard !groups.isEmpty else {
            errorMessage = "没有可拆分的页面。"
            return
        }
        let directory = outputDirectory
        var created = 0
        for (offset, group) in groups.enumerated() {
            let output = PDFDocument()
            for (position, pageIndex) in group.enumerated() {
                if let page = document.page(at: pageIndex), let copy = page.copy() as? PDFPage {
                    output.insert(copy, at: position)
                }
            }
            let name = "\(model.title) 拆分 \(offset + 1).pdf"
            let url = DocumentStore.uniqueURL(named: name, in: directory)
            if output.write(to: url) {
                created += 1
            }
        }
        DocumentStore.notifyChange()
        errorMessage = created > 0 ? "已生成 \(created) 个拆分文件。" : "拆分失败。"
    }

    /// Splits and extracts must land inside the library so they show up right
    /// away; files opened from the WebDAV cache fall back to the library root.
    private var outputDirectory: URL {
        let documents = DocumentStore.documentsDirectory.standardizedFileURL
        let source = model.url.deletingLastPathComponent().standardizedFileURL
        if source.path == documents.path || source.path.hasPrefix(documents.path + "/") {
            return source
        }
        return documents
    }

    private func merge(_ result: Result<URL, Error>) {
        guard let document = model.document else { return }
        do {
            let url = try result.get()
            let isScoped = url.startAccessingSecurityScopedResource()
            defer {
                if isScoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let other = PDFDocument(url: url) else {
                errorMessage = "无法打开要合并的 PDF。"
                return
            }
            for index in 0..<other.pageCount {
                if let page = other.page(at: index), let copy = page.copy() as? PDFPage {
                    document.insert(copy, at: document.pageCount)
                }
            }
            model.save()
            reload()
        } catch {
            errorMessage = "合并失败：\(error.localizedDescription)"
        }
    }
}

struct SplitSheet: View {
    enum SplitRequest {
        case every(Int)
        case ranges([[Int]])
    }

    enum Mode: String, CaseIterable, Identifiable {
        case everyN
        case customRanges

        var id: String { rawValue }

        var title: String {
            switch self {
            case .everyN: return "每 N 页拆分"
            case .customRanges: return "自定义页码区间"
            }
        }
    }

    enum SplitError: LocalizedError {
        case empty
        case invalidToken(String)
        case emptyRange

        var errorDescription: String? {
            switch self {
            case .empty:
                return "请输入页码区间，例如 1-3, 4-6。"
            case .invalidToken(let token):
                return "页码区间无效：\(token)"
            case .emptyRange:
                return "拆分区间不能为空。"
            }
        }
    }

    let pageCount: Int
    let onConfirm: (SplitRequest) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .everyN
    @State private var everyNText = "1"
    @State private var rangesText = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("拆分方式", selection: $mode) {
                        ForEach(Mode.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                switch mode {
                case .everyN:
                    Section {
                        TextField("每份页数", text: $everyNText)
                            .keyboardType(.numberPad)
                    } header: {
                        Text("每 N 页拆分")
                    } footer: {
                        Text("共 \(pageCount) 页，将按每份 N 页生成多份 PDF。")
                    }
                case .customRanges:
                    Section {
                        TextField("例如 1-3, 4-6", text: $rangesText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("自定义页码区间")
                    } footer: {
                        Text("页码从 1 开始，最大 \(pageCount) 页；区间之间用逗号分隔，单个页码可直接写数字。")
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("拆分 PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("拆分") { confirm() }
                }
            }
        }
    }

    private func confirm() {
        switch mode {
        case .everyN:
            let trimmed = everyNText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Int(trimmed), value >= 1 else {
                errorMessage = "请输入大于 0 的整数 N。"
                return
            }
            guard value <= pageCount else {
                errorMessage = "每份页数不能超过总页数（\(pageCount) 页）。"
                return
            }
            onConfirm(.every(value))
            dismiss()
        case .customRanges:
            do {
                let ranges = try Self.parseRanges(rangesText, pageCount: pageCount)
                onConfirm(.ranges(ranges))
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    static func parseRanges(_ input: String, pageCount: Int) throws -> [[Int]] {
        let normalized = input.replacingOccurrences(of: "，", with: ",")
        let tokens = normalized
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { throw SplitError.empty }
        var groups: [[Int]] = []
        for token in tokens {
            let parts = token
                .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 1 {
                guard let page = Int(parts[0]), page >= 1, page <= pageCount else {
                    throw SplitError.invalidToken(token)
                }
                groups.append([page - 1])
            } else if parts.count == 2 {
                guard let start = Int(parts[0]), let end = Int(parts[1]),
                      start >= 1, end <= pageCount, start <= end else {
                    throw SplitError.invalidToken(token)
                }
                groups.append(Array((start - 1)...(end - 1)))
            } else {
                throw SplitError.invalidToken(token)
            }
        }
        guard groups.allSatisfy({ !$0.isEmpty }) else { throw SplitError.emptyRange }
        return groups
    }
}
