import SwiftUI
import UniformTypeIdentifiers

struct FolderRoute: Hashable {
    let url: URL
}

struct LibraryView: View {
    @State private var documents: [DocumentItem] = []
    @State private var folders: [URL] = []
    @State private var recent: [DocumentItem] = []
    @State private var showNewFolder = false
    @State private var searchText = ""
    @State private var isImporting = false
    @State private var isShowingSettings = false
    @State private var isShowingScanner = false
    @State private var errorMessage: String?
    @State private var renameItem: DocumentItem?
    @State private var renameText = ""
    @State private var deleteItem: DocumentItem?

    private var filtered: [DocumentItem] {
        guard !searchText.isEmpty else { return documents }
        return documents.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !folders.isEmpty && searchText.isEmpty {
                    Section("文件夹") {
                        ForEach(folders, id: \.self) { folder in
                            NavigationLink(value: FolderRoute(url: folder)) {
                                Label(folder.lastPathComponent, systemImage: "folder")
                            }
                        }
                    }
                }

                if !recent.isEmpty && searchText.isEmpty {
                    Section("最近") {
                        ForEach(recent) { item in
                            NavigationLink(value: item.url) {
                                row(for: item)
                            }
                            .contextMenu { contextMenu(for: item) }
                        }
                    }
                }

                Section("全部") {
                    if filtered.isEmpty {
                        ContentUnavailableView(
                            "没有 PDF",
                            systemImage: "doc.richtext",
                            description: Text("点右上角 + 导入或扫描 PDF。")
                        )
                    } else {
                        ForEach(filtered) { item in
                            NavigationLink(value: item.url) {
                                row(for: item)
                            }
                            .contextMenu { contextMenu(for: item) }
                        }
                    }
                }
            }
            .navigationTitle("文库")
            .navigationDestination(for: URL.self) { url in
                PDFViewerView(url: url)
            }
            .navigationDestination(for: FolderRoute.self) { route in
                FolderView(folder: route.url)
            }
            .searchable(text: $searchText, prompt: "搜索 PDF")
            .dropDestination(for: URL.self) { items, _ in
                var imported = false
                for url in items {
                    if (try? DocumentStore.importDocument(from: url)) != nil {
                        imported = true
                    }
                }
                if imported {
                    reload()
                }
                return imported
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Label("设置", systemImage: "gear")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            isImporting = true
                        } label: {
                            Label("导入 PDF", systemImage: "doc.badge.plus")
                        }
                        Button {
                            isShowingScanner = true
                        } label: {
                            Label("扫描文档", systemImage: "doc.viewfinder")
                        }
                        Button {
                            showNewFolder = true
                        } label: {
                            Label("新建文件夹", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Label("添加", systemImage: "plus")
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
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showNewFolder) {
                NewFolderSheet { name in
                    do {
                        _ = try DocumentStore.createFolder(named: name)
                        reload()
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }
            }
            .fullScreenCover(isPresented: $isShowingScanner) {
                DocumentScannerView { images in
                    isShowingScanner = false
                    saveScan(images)
                } onCancel: {
                    isShowingScanner = false
                } onError: { error in
                    isShowingScanner = false
                    errorMessage = "扫描失败：\(error.localizedDescription)"
                }
                .ignoresSafeArea()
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

    @ViewBuilder
    private func contextMenu(for item: DocumentItem) -> some View {
        Button {
            renameItem = item
            renameText = item.name
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button {
            duplicate(item)
        } label: {
            Label("复制一份", systemImage: "plus.square.on.square")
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

    private func reload() {
        folders = DocumentStore.listFolders()
        documents = DocumentStore.listDocuments()
        recent = RecentStore.items()
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() {
                try DocumentStore.importDocument(from: url)
            }
            reload()
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func saveScan(_ images: [UIImage]) {
        do {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let title = "扫描 \(formatter.string(from: Date()))"
            _ = try ScanService.makePDF(from: images, title: title)
            reload()
        } catch {
            errorMessage = "保存扫描件失败：\(error.localizedDescription)"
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

    private func duplicate(_ item: DocumentItem) {
        do {
            _ = try DocumentStore.duplicate(item.url)
            reload()
        } catch {
            errorMessage = "复制失败：\(error.localizedDescription)"
        }
    }
}
