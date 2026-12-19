import SwiftUI
import UniformTypeIdentifiers

struct OpenedDocument: Identifiable {
    let id = UUID()
    let url: URL
    /// Remote href when the cached file came from WebDAV; enables upload-back.
    let href: String?
}

struct WebDAVAccountsView: View {
    @StateObject private var store = WebDAVAccountStore()
    @State private var showAdd = false
    @State private var editingAccount: WebDAVAccount?

    var body: some View {
        List {
            if store.accounts.isEmpty {
                ContentUnavailableView(
                    "还没有 WebDAV 服务器",
                    systemImage: "externaldrive",
                    description: Text("点右上角 + 添加服务器。")
                )
            } else {
                ForEach(store.accounts) { account in
                    NavigationLink {
                        WebDAVBrowserView(account: account)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.name)
                            Text(account.baseURL)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button {
                            editingAccount = account
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            store.delete(account)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("WebDAV 服务器")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAdd = true
                } label: {
                    Label("添加", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            WebDAVAccountEditor(store: store, account: nil)
        }
        .sheet(item: $editingAccount) { account in
            WebDAVAccountEditor(store: store, account: account)
        }
    }
}

struct WebDAVAccountEditor: View {
    @ObservedObject var store: WebDAVAccountStore
    let account: WebDAVAccount?
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var baseURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var allowSelfSigned = false
    @State private var fingerprint = ""
    @State private var status = ""
    @State private var isTesting = false
    @State private var probe: CertificateProbe?

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    TextField("名称", text: $name)
                    TextField("地址（https://...）", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                }

                Section("自签证书") {
                    Toggle("信任自签证书", isOn: $allowSelfSigned)
                    if allowSelfSigned {
                        TextField("SHA-256 证书指纹", text: $fingerprint)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("探测证书指纹") {
                            probeFingerprint()
                        }
                        Text("默认拒绝自签证书；只有指纹匹配时才信任。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button("测试连接") {
                        testConnection()
                    }
                    .disabled(isTesting)
                    if isTesting {
                        ProgressView()
                    }
                    if !status.isEmpty {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(account == nil ? "添加 WebDAV" : "编辑 WebDAV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
            .onAppear {
                load()
            }
        }
    }

    private func load() {
        guard let account else { return }
        name = account.name
        baseURL = account.baseURL
        username = account.username
        allowSelfSigned = account.allowSelfSigned
        fingerprint = account.certificateFingerprint
        password = store.password(for: account)
    }

    private func makeAccount() -> WebDAVAccount {
        WebDAVAccount(
            id: account?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "WebDAV" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username,
            allowSelfSigned: allowSelfSigned,
            certificateFingerprint: fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func save() {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: trimmedURL) != nil, !trimmedURL.isEmpty else {
            status = "服务器地址无效。"
            return
        }
        let value = makeAccount()
        if account == nil {
            store.add(value, password: password)
        } else {
            store.update(value, password: password)
        }
        dismiss()
    }

    private func testConnection() {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            status = "服务器地址无效。"
            return
        }
        _ = url
        let value = makeAccount()
        let client = WebDAVClient(account: value, password: password)
        isTesting = true
        status = "正在连接…"
        Task {
            do {
                let entries = try await client.list(path: nil)
                status = "连接成功，根目录 \(entries.count) 项。"
            } catch {
                status = "连接失败：\(error.localizedDescription)"
            }
            isTesting = false
        }
    }

    private func probeFingerprint() {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            status = "服务器地址无效。"
            return
        }
        let probe = CertificateProbe()
        self.probe = probe
        status = "正在探测证书指纹…"
        probe.probe(url: url) { value in
            if let value {
                fingerprint = value
                status = "证书指纹：\(value)"
            } else {
                status = "未能获取证书指纹。"
            }
        }
    }
}

struct WebDAVBrowserView: View {
    let account: WebDAVAccount

    var body: some View {
        WebDAVDirectoryView(account: account, href: nil)
            .navigationDestination(for: WebDAVEntry.self) { entry in
                WebDAVDirectoryView(account: account, href: entry.href)
                    .navigationTitle(entry.name)
            }
            .navigationTitle(account.name)
    }
}

struct WebDAVDirectoryView: View {
    let account: WebDAVAccount
    let href: String?

    @State private var entries: [WebDAVEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renameEntry: WebDAVEntry?
    @State private var renameText = ""
    @State private var isImporting = false
    @State private var showLibraryPicker = false
    @State private var opened: OpenedDocument?

    var body: some View {
        List {
            if isLoading && entries.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            ForEach(entries) { entry in
                if entry.isCollection {
                    NavigationLink(value: entry) {
                        row(for: entry)
                    }
                    .swipeActions(edge: .trailing) {
                        deleteButton(for: entry)
                        renameButton(for: entry)
                        copyButton(for: entry)
                    }
                } else {
                    Button {
                        Task { await open(entry) }
                    } label: {
                        row(for: entry)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions(edge: .trailing) {
                        deleteButton(for: entry)
                        renameButton(for: entry)
                        copyButton(for: entry)
                    }
                }
            }
        }
        .overlay {
            if !isLoading && entries.isEmpty && errorMessage == nil {
                ContentUnavailableView("空目录", systemImage: "folder")
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showNewFolder = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        isImporting = true
                    } label: {
                        Label("上传 PDF", systemImage: "arrow.up.doc")
                    }
                    Button {
                        showLibraryPicker = true
                    } label: {
                        Label("从 PDFX 文库上传", systemImage: "books.vertical")
                    }
                    Button {
                        Task { await load() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Label("操作", systemImage: "ellipsis.circle")
                }
            }
        }
        .task {
            await load()
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf]) { result in
            Task { await upload(result) }
        }
        .sheet(item: $opened) { item in
            NavigationStack {
                PDFViewerView(
                    url: item.url,
                    isModal: true,
                    remoteUploadHandler: remoteUploadHandler(for: item)
                )
            }
        }
        .sheet(isPresented: $showLibraryPicker) {
            LibraryDocumentPicker { url in
                Task { await uploadLocal(url) }
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("名称", text: $newFolderName)
            Button("取消", role: .cancel) {
                newFolderName = ""
            }
            Button("创建") {
                let value = newFolderName
                newFolderName = ""
                Task { await makeFolder(value) }
            }
        }
        .alert("重命名", isPresented: renameBinding) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) {
                renameEntry = nil
            }
            Button("确定") {
                let entry = renameEntry
                let value = renameText
                renameEntry = nil
                if let entry {
                    Task { await rename(entry, to: value) }
                }
            }
        }
        .alert("提示", isPresented: errorBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renameEntry != nil },
            set: { newValue in
                if !newValue {
                    renameEntry = nil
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

    private func row(for entry: WebDAVEntry) -> some View {
        HStack {
            Label(entry.name, systemImage: entry.isCollection ? "folder" : "doc")
            Spacer()
            if let size = entry.size, !entry.isCollection {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func deleteButton(for entry: WebDAVEntry) -> some View {
        Button(role: .destructive) {
            Task { await delete(entry) }
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func renameButton(for entry: WebDAVEntry) -> some View {
        Button {
            renameEntry = entry
            renameText = entry.name
        } label: {
            Label("重命名", systemImage: "pencil")
        }
    }

    private func copyButton(for entry: WebDAVEntry) -> some View {
        Button {
            Task { await copyEntry(entry) }
        } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
    }

    private func makeClient() -> WebDAVClient {
        WebDAVClient(
            account: account,
            password: KeychainStore.password(account: account.id.uuidString) ?? ""
        )
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let client = makeClient()
            let raw = try await client.list(path: href)
            // PROPFIND with Depth: 1 includes the collection itself. Compare
            // canonical absolute paths instead of href strings so "/dav/" and
            // "/dav" (or percent-encoded variants) are recognised as the same entry.
            let currentPath = client.url(for: href).map { WebDAVClient.normalizedPath(of: $0) }
            entries = raw
                .filter { entry in
                    guard let currentPath,
                          let entryURL = client.url(for: entry.href) else { return true }
                    return WebDAVClient.normalizedPath(of: entryURL) != currentPath
                }
                .sorted { lhs, rhs in
                    if lhs.isCollection != rhs.isCollection {
                        return lhs.isCollection
                    }
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remoteUploadHandler(for item: OpenedDocument) -> RemoteDocumentUploadHandler? {
        guard let href = item.href else { return nil }
        return { data in
            let client = self.makeClient()
            try await client.upload(data: data, to: href)
            await self.load()
        }
    }

    private func open(_ entry: WebDAVEntry) async {
        do {
            let client = makeClient()
            let data = try await client.download(href: entry.href)
            let safeName = entry.name.replacingOccurrences(of: "/", with: "_")
            let url = DocumentStore.webDAVCacheDirectory.appendingPathComponent(safeName)
            try data.write(to: url, options: .atomic)
            opened = OpenedDocument(url: url, href: entry.href)
        } catch {
            errorMessage = "打开失败：\(error.localizedDescription)"
        }
    }

    private func uploadLocal(_ url: URL) async {
        do {
            let data = try Data(contentsOf: url)
            let client = makeClient()
            let target = client.childHref(of: href, name: url.lastPathComponent)
            try await client.upload(data: data, to: target)
            await load()
        } catch {
            errorMessage = "上传失败：\(error.localizedDescription)"
        }
    }

    private func upload(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            let isScoped = url.startAccessingSecurityScopedResource()
            defer {
                if isScoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let data = try Data(contentsOf: url)
            let client = makeClient()
            let target = client.childHref(of: href, name: url.lastPathComponent)
            try await client.upload(data: data, to: target)
            await load()
        } catch {
            errorMessage = "上传失败：\(error.localizedDescription)"
        }
    }

    private func makeFolder(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let client = makeClient()
            let target = client.childHref(of: href, name: trimmed)
            try await client.makeCollection(href: target)
            await load()
        } catch {
            errorMessage = "创建失败：\(error.localizedDescription)"
        }
    }

    private func rename(_ entry: WebDAVEntry, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entry.name else { return }
        do {
            let client = makeClient()
            let target = client.childHref(of: href, name: trimmed)
            try await client.move(from: entry.href, to: target)
            await load()
        } catch {
            errorMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    private func delete(_ entry: WebDAVEntry) async {
        do {
            let client = makeClient()
            try await client.delete(href: entry.href)
            await load()
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private func copyEntry(_ entry: WebDAVEntry) async {
        do {
            let client = makeClient()
            let name = copyName(for: entry.name)
            let target = client.childHref(of: href, name: name)
            try await client.copy(from: entry.href, to: target)
            await load()
        } catch {
            errorMessage = "复制失败：\(error.localizedDescription)"
        }
    }

    private func copyName(for name: String) -> String {
        let nsName = name as NSString
        let base = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        return ext.isEmpty ? "\(base) 副本" : "\(base) 副本.\(ext)"
    }
}

struct LibraryDocumentPicker: View {
    let onPick: @MainActor (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var documents: [DocumentItem] = []

    var body: some View {
        NavigationStack {
            List {
                if documents.isEmpty {
                    ContentUnavailableView(
                        "文库中没有 PDF",
                        systemImage: "doc.richtext",
                        description: Text("先在 PDFX 文库导入 PDF。")
                    )
                } else {
                    ForEach(documents) { item in
                        Button {
                            onPick(item.url)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.fileName)
                                    .foregroundStyle(.primary)
                                Text(folderLabel(for: item.url))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("从 PDFX 文库上传")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                documents = DocumentStore.listAllDocuments()
            }
        }
    }

    private func folderLabel(for url: URL) -> String {
        let base = DocumentStore.documentsDirectory.path
        guard url.path.hasPrefix(base + "/") else { return "文库" }
        let relative = String(url.path.dropFirst(base.count + 1))
        let folder = (relative as NSString).deletingLastPathComponent
        return folder.isEmpty ? "文库根目录" : folder
    }
}
