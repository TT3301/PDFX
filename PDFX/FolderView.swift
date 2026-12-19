import SwiftUI
import UniformTypeIdentifiers

struct FolderView: View {
    let folder: URL

    @State private var documents: [DocumentItem] = []
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var renameItem: DocumentItem?
    @State private var renameText = ""
    @State private var deleteItem: DocumentItem?
    @State private var moveItem: DocumentItem?

    var body: some View {
        List {
            if documents.isEmpty {
                ContentUnavailableView(
                    "文件夹是空的",
                    systemImage: "folder",
                    description: Text("点右上角 + 导入 PDF。")
                )
            } else {
                ForEach(documents) { item in
                    NavigationLink(value: item.url) {
                        row(for: item)
                    }
                    .contextMenu {
                        Button {
                            renameItem = item
                            renameText = item.name
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button {
                            moveItem = item
                        } label: {
                            Label("移动到…", systemImage: "folder")
                        }
                        ShareLink(item: item.url) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteItem = item
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle(folder.lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isImporting = true
                } label: {
                    Label("导入", systemImage: "plus")
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: true
        ) { result in
            importFiles(result)
        }
        .sheet(item: $moveItem) { item in
            MoveDocumentSheet(item: item) { destination in
                move(item, to: destination)
            }
        }
        .alert("重命名", isPresented: renameBinding) {
            TextField("文件名", text: $renameText)
            Button("取消", role: .cancel) {
                renameItem = nil
            }
            Button("确定") {
                performRename()
            }
        }
        .confirmationDialog("删除这个 PDF？", isPresented: deleteBinding, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                performDelete()
            }
            Button("取消", role: .cancel) {
                deleteItem = nil
            }
        } message: {
            Text(deleteItem?.fileName ?? "")
        }
        .alert("提示", isPresented: errorBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pdfxLibraryDidChange)) { _ in
            reload()
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renameItem != nil },
            set: { newValue in
                if !newValue {
                    renameItem = nil
                }
            }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deleteItem != nil },
            set: { newValue in
                if !newValue {
                    deleteItem = nil
                }
            }
        )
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

    private func row(for item: DocumentItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(item.fileName, systemImage: "doc.richtext")
            Text(item.modified, style: .date)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func reload() {
        documents = DocumentStore.listDocuments(in: folder)
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() {
                try DocumentStore.importDocument(from: url, to: folder)
            }
            reload()
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func performRename() {
        guard let item = renameItem else { return }
        do {
            _ = try DocumentStore.rename(item.url, to: renameText)
            renameItem = nil
            reload()
        } catch {
            errorMessage = "重命名失败：\(error.localizedDescription)"
            renameItem = nil
        }
    }

    private func performDelete() {
        guard let item = deleteItem else { return }
        do {
            try DocumentStore.delete(item.url)
            deleteItem = nil
            reload()
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
            deleteItem = nil
        }
    }

    private func move(_ item: DocumentItem, to destination: URL) {
        do {
            _ = try DocumentStore.moveDocument(item.url, to: destination)
            reload()
        } catch {
            errorMessage = "移动失败：\(error.localizedDescription)"
        }
    }
}

struct MoveDocumentSheet: View {
    let item: DocumentItem
    let onMove: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var folders: [URL] = []

    private var currentDirectory: URL {
        item.url.deletingLastPathComponent().standardizedFileURL
    }

    var body: some View {
        NavigationStack {
            List {
                Section("文库") {
                    destinationRow(title: "文库根目录", url: DocumentStore.documentsDirectory)
                }
                if !folders.isEmpty {
                    Section("文件夹") {
                        ForEach(folders, id: \.self) { folder in
                            destinationRow(title: folder.lastPathComponent, url: folder)
                        }
                    }
                }
            }
            .navigationTitle("移动到…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                folders = DocumentStore.listFolders()
            }
        }
    }

    private func destinationRow(title: String, url: URL) -> some View {
        let isCurrent = url.standardizedFileURL == currentDirectory
        return Button {
            onMove(url)
            dismiss()
        } label: {
            HStack {
                Label(title, systemImage: "folder")
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(isCurrent)
    }
}

struct NewFolderSheet: View {
    let onCreate: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("文件夹名称", text: $name)
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("新建文件夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        if let error = onCreate(name) {
                            errorMessage = error
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
