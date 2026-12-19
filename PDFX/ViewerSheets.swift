import PDFKit
import SwiftUI

struct SearchSheet: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if model.isSearching {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在搜索…")
                            .foregroundStyle(.secondary)
                    }
                } else if model.searchResults.isEmpty && !query.isEmpty {
                    Text("没有找到匹配结果。")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(model.searchResults.enumerated()), id: \.offset) { _, selection in
                    Button {
                        model.go(to: selection)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selection.string ?? "")
                                .lineLimit(3)
                                .foregroundStyle(.primary)
                            Text("第 \(pageNumber(selection)) 页")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: "输入关键词")
            .onSubmit(of: .search) {
                model.performSearch(query)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索") { model.performSearch(query) }
                        .disabled(model.isSearching)
                }
            }
        }
    }

    private func pageNumber(_ selection: PDFSelection) -> Int {
        guard let page = selection.pages.first, let document = model.document else { return 0 }
        return document.index(for: page) + 1
    }
}

struct OutlineSheet: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.outlineItems) { item in
                Button {
                    model.goToPage(item.pageIndex)
                    dismiss()
                } label: {
                    HStack {
                        Text(item.label)
                            .padding(.leading, CGFloat(item.depth) * 16)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(item.pageIndex + 1)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if model.outlineItems.isEmpty {
                    ContentUnavailableView("没有目录", systemImage: "list.bullet.indent")
                }
            }
            .navigationTitle("目录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct BookmarksSheet: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.bookmarks, id: \.self) { page in
                    Button {
                        model.goToPage(page)
                        dismiss()
                    } label: {
                        Text("第 \(page + 1) 页")
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            model.removeBookmark(page)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .overlay {
                if model.bookmarks.isEmpty {
                    ContentUnavailableView("没有书签", systemImage: "bookmark")
                }
            }
            .navigationTitle("书签")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct OCRResultView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("OCR 结果")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: text) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}

struct EncryptionSheet: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("设置密码") {
                    SecureField("新密码", text: $password)
                    SecureField("确认密码", text: $confirmation)
                    Button("加密保存") {
                        guard !password.isEmpty else {
                            errorMessage = "密码不能为空。"
                            return
                        }
                        guard password == confirmation else {
                            errorMessage = "两次输入的密码不一致。"
                            return
                        }
                        if model.encrypt(password: password) {
                            dismiss()
                        } else {
                            errorMessage = model.alertMessage
                        }
                    }
                }
                Section {
                    Button("移除密码", role: .destructive) {
                        if model.removeEncryption() {
                            dismiss()
                        } else {
                            errorMessage = model.alertMessage
                        }
                    }
                } footer: {
                    Text("移除密码会以无加密方式重写当前 PDF。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("密码与加密")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct TextEditSheet: View {
    @ObservedObject var model: PDFViewerModel
    @Environment(\.dismiss) private var dismiss
    @State private var editingRun: PDFTextRun?
    @State private var newText = ""
    @State private var editMode: TextEditMode = .fit

    var body: some View {
        NavigationStack {
            List {
                if model.textRuns.isEmpty {
                    ContentUnavailableView(
                        "没有可编辑文本",
                        systemImage: "text.cursor",
                        description: Text("该 PDF 没有可识别的文本对象。")
                    )
                } else {
                    ForEach(model.textRuns) { run in
                        Button {
                            editingRun = run
                            newText = run.text
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(run.text)
                                    .lineLimit(2)
                                    .foregroundStyle(.primary)
                                Text("第 \(run.pageIndex + 1) 页")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("文本编辑")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $editingRun) { run in
                NavigationStack {
                    Form {
                        Section("原始文本") {
                            Text(run.text)
                        }
                        Section("新文本") {
                            TextEditor(text: $newText)
                                .frame(minHeight: 120)
                        }
                        Section {
                            Picker("修改方式", selection: $editMode) {
                                ForEach(TextEditMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            Text("仅替换：只改原文本对象。自动缩小字号：长文本缩小以适应原宽度。自动重排（实验性）：按原宽度换行，并下移同列下方对象；复杂版式可能变形。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("保存修改") {
                                model.replaceText(run: run, newText: newText, mode: editMode)
                                editingRun = nil
                            }
                        }
                    }
                    .navigationTitle("编辑文本")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { editingRun = nil }
                        }
                    }
                }
            }
        }
    }
}

struct SignaturePadView: View {
    let onDone: ([[CGPoint]]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("在下方签名")
                    .font(.headline)
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white)
                    Path { path in
                        for stroke in strokes + [current] {
                            guard let first = stroke.first else { continue }
                            path.move(to: first)
                            for point in stroke.dropFirst() {
                                path.addLine(to: point)
                            }
                        }
                    }
                    .stroke(Color.black, lineWidth: 2)
                }
                .frame(height: 240)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.4))
                )
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            current.append(value.location)
                        }
                        .onEnded { _ in
                            if current.count >= 2 {
                                strokes.append(current)
                            }
                            current = []
                        }
                )
                HStack {
                    Button("清除") {
                        strokes = []
                        current = []
                    }
                    Spacer()
                    Button("取消") { dismiss() }
                    Button("插入签名") {
                        if !current.isEmpty {
                            strokes.append(current)
                            current = []
                        }
                        onDone(strokes)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .navigationTitle("签名")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
