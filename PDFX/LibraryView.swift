import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct FolderRoute: Hashable {
    let url: URL
}

struct LibraryView: View {
    @State private var navigationPath = NavigationPath()
    @State private var documents: [DocumentItem] = []
    @State private var allDocuments: [DocumentItem] = []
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
    @State private var renameFolderTarget: URL?
    @State private var renameFolderText = ""
    @State private var deleteFolderTarget: URL?
    @State private var moveItem: DocumentItem?

    private var filtered: [DocumentItem] {
        guard !searchText.isEmpty else { return documents }
        return allDocuments.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.fileName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            List {
                if !folders.isEmpty && searchText.isEmpty {
                    Section("文件夹") {
                        ForEach(folders, id: \.self) { folder in
                            NavigationLink(value: FolderRoute(url: folder)) {
                                Label(folder.lastPathComponent, systemImage: "folder")
                            }
                            .contextMenu { folderContextMenu(for: folder) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleteFolderTarget = folder
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    beginRenameFolder(folder)
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                .tint(.blue)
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
                                row(for: item, showsFolder: !searchText.isEmpty)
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
                            startScan()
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
            .sheet(item: $moveItem) { item in
                MoveDocumentSheet(item: item) { destination in
                    move(item, to: destination)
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
            .alert("重命名文件夹", isPresented: renameFolderBinding) {
                TextField("文件夹名称", text: $renameFolderText)
                Button("取消", role: .cancel) {
                    renameFolderTarget = nil
                }
                Button("确定") {
                    performRenameFolder()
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
            .confirmationDialog("删除这个文件夹？", isPresented: deleteFolderBinding, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    performDeleteFolder()
                }
                Button("取消", role: .cancel) {
                    deleteFolderTarget = nil
                }
            } message: {
                Text("将删除文件夹「\(deleteFolderTarget?.lastPathComponent ?? "")」及其中所有文档。")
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
            .onOpenURL { url in
                openExternalDocument(url)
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

    private var renameFolderBinding: Binding<Bool> {
        Binding(
            get: { renameFolderTarget != nil },
            set: { newValue in
                if !newValue {
                    renameFolderTarget = nil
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

    private var deleteFolderBinding: Binding<Bool> {
        Binding(
            get: { deleteFolderTarget != nil },
            set: { newValue in
                if !newValue {
                    deleteFolderTarget = nil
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

    private func row(for item: DocumentItem, showsFolder: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(item.fileName, systemImage: "doc.richtext")
            if showsFolder {
                Text(folderLabel(for: item.url))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(item.modified, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
            moveItem = item
        } label: {
            Label("移动到…", systemImage: "folder")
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

    @ViewBuilder
    private func folderContextMenu(for folder: URL) -> some View {
        Button {
            beginRenameFolder(folder)
        } label: {
            Label("重命名文件夹", systemImage: "pencil")
        }
        Button(role: .destructive) {
            deleteFolderTarget = folder
        } label: {
            Label("删除文件夹", systemImage: "trash")
        }
    }

    private func folderLabel(for url: URL) -> String {
        let base = DocumentStore.documentsDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { return "文库" }
        let relative = String(path.dropFirst(base.count + 1))
        let folder = (relative as NSString).deletingLastPathComponent
        return folder.isEmpty ? "文库根目录" : folder
    }

    private func reload() {
        folders = DocumentStore.listFolders()
        documents = DocumentStore.listDocuments()
        allDocuments = DocumentStore.listAllDocuments()
        recent = RecentStore.items()
    }

    private func startScan() {
        guard VNDocumentCameraViewController.isSupported else {
            errorMessage = "当前设备不支持文档扫描。"
            return
        }
        isShowingScanner = true
    }

    private func openExternalDocument(_ url: URL) {
        let base = DocumentStore.documentsDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(base + "/") {
            navigate(to: url)
            return
        }
        do {
            let imported = try DocumentStore.importDocument(from: url)
            reload()
            navigate(to: imported)
        } catch {
            errorMessage = "打开失败：\(error.localizedDescription)"
        }
    }

    private func navigate(to url: URL) {
        var path = NavigationPath()
        path.append(url)
        navigationPath = path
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

    private func beginRenameFolder(_ folder: URL) {
        renameFolderTarget = folder
        renameFolderText = folder.lastPathComponent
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

    private func performRenameFolder() {
        guard let folder = renameFolderTarget else { return }
        do {
            _ = try DocumentStore.renameFolder(folder, to: renameFolderText)
            renameFolderTarget = nil
            reload()
        } catch {
            errorMessage = "重命名失败：\(error.localizedDescription)"
            renameFolderTarget = nil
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

    private func performDeleteFolder() {
        guard let folder = deleteFolderTarget else { return }
        do {
            try DocumentStore.delete(folder)
            deleteFolderTarget = nil
            reload()
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
            deleteFolderTarget = nil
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

    private func move(_ item: DocumentItem, to destination: URL) {
        do {
            _ = try DocumentStore.moveDocument(item.url, to: destination)
            reload()
        } catch {
            errorMessage = "移动失败：\(error.localizedDescription)"
        }
    }
}
