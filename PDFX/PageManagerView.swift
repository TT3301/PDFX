import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PageManagerView: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss

    @State private var selected: Set<Int> = []
    @State private var thumbnails: [Int: UIImage] = [:]
    @State private var pageCount = 0
    @State private var showMergeImporter = false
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
                    }
                }
                .padding()
            }
            .navigationTitle("页面管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        model.refreshPages()
                        model.save()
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
            .fileImporter(isPresented: $showMergeImporter, allowedContentTypes: [.pdf]) { result in
                merge(result)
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

    private func reload() {
        guard let document = model.document else { return }
        pageCount = document.pageCount
        var images: [Int: UIImage] = [:]
        for index in 0..<document.pageCount {
            if let page = document.page(at: index) {
                images[index] = page.thumbnail(of: CGSize(width: 140, height: 180), for: .mediaBox)
            }
        }
        thumbnails = images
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
        let url = DocumentStore.uniqueURL(named: "\(model.title) 提取.pdf")
        guard output.write(to: url) else {
            errorMessage = "提取页面失败。"
            return
        }
        DocumentStore.notifyChange()
        errorMessage = "已提取为：\(url.lastPathComponent)"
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
