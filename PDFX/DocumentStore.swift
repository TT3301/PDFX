import Foundation

extension Notification.Name {
    static let pdfxLibraryDidChange = Notification.Name("PDFXLibraryDidChange")
}

struct DocumentItem: Identifiable, Hashable {
    let url: URL

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var fileName: String { url.lastPathComponent }
    var modified: Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}

enum DocumentStoreError: LocalizedError {
    case invalidDocumentType
    case invalidName
    case alreadyExists(String)

    var errorDescription: String? {
        switch self {
        case .invalidDocumentType:
            return "只能导入 PDF 文件。"
        case .invalidName:
            return "文件名无效。"
        case .alreadyExists(let name):
            return "已存在同名文件：\(name)"
        }
    }
}

enum DocumentStore {
    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var webDAVCacheDirectory: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WebDAV", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func listDocuments() -> [DocumentItem] {
        listDocuments(in: documentsDirectory)
    }

    /// Every PDF in the library, including files nested in folders.
    static func listAllDocuments() -> [DocumentItem] {
        guard let enumerator = FileManager.default.enumerator(
            at: documentsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var items: [DocumentItem] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "pdf" {
            items.append(DocumentItem(url: url))
        }
        return items.sorted { $0.modified > $1.modified }
    }

    static func listDocuments(in directory: URL) -> [DocumentItem] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .map { DocumentItem(url: $0) }
            .sorted { $0.modified > $1.modified }
    }

    static func listFolders() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: documentsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    @discardableResult
    static func createFolder(named name: String) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DocumentStoreError.invalidName }
        let url = documentsDirectory.appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw DocumentStoreError.alreadyExists(trimmed)
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        notifyChange()
        return url
    }

    @discardableResult
    static func importDocument(from source: URL, to directory: URL? = nil) throws -> URL {
        guard source.pathExtension.lowercased() == "pdf" else {
            throw DocumentStoreError.invalidDocumentType
        }
        let isScoped = source.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                source.stopAccessingSecurityScopedResource()
            }
        }
        let destination = uniqueURL(named: source.lastPathComponent, in: directory)
        try FileManager.default.copyItem(at: source, to: destination)
        notifyChange()
        return destination
    }

    static func uniqueURL(named fileName: String, in directory: URL? = nil) -> URL {
        let target = directory ?? documentsDirectory
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = target.appendingPathComponent(fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = target.appendingPathComponent("\(base) \(index).\(ext)")
            index += 1
        }
        return candidate
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DocumentStoreError.invalidName }
        let fileName = trimmed.lowercased().hasSuffix(".pdf") ? trimmed : "\(trimmed).pdf"
        let destination = url.deletingLastPathComponent().appendingPathComponent(fileName)
        guard destination != url else { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DocumentStoreError.alreadyExists(fileName)
        }
        try FileManager.default.moveItem(at: url, to: destination)
        notifyChange()
        return destination
    }

    static func duplicate(_ url: URL) throws -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let destination = uniqueURL(named: "\(base) 副本.pdf")
        try FileManager.default.copyItem(at: url, to: destination)
        notifyChange()
        return destination
    }

    static func delete(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
        notifyChange()
    }

    static func notifyChange() {
        NotificationCenter.default.post(name: .pdfxLibraryDidChange, object: nil)
    }
}

enum RecentStore {
    private static let key = "pdfx.recentDocuments"

    static func mark(_ url: URL) {
        let base = DocumentStore.documentsDirectory.path
        // Only library files belong in recents; WebDAV cache files live outside it.
        guard url.path.hasPrefix(base + "/") else { return }
        let relative = String(url.path.dropFirst(base.count + 1))
        var names = UserDefaults.standard.stringArray(forKey: key) ?? []
        names.removeAll { $0 == relative }
        names.insert(relative, at: 0)
        if names.count > 20 { names = Array(names.prefix(20)) }
        UserDefaults.standard.set(names, forKey: key)
    }

    static func items(limit: Int = 5) -> [DocumentItem] {
        let names = UserDefaults.standard.stringArray(forKey: key) ?? []
        let items = names.compactMap { name -> DocumentItem? in
            let url = DocumentStore.documentsDirectory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return DocumentItem(url: url)
        }
        return Array(items.prefix(limit))
    }
}
