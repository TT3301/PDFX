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
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: documentsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .map { DocumentItem(url: $0) }
            .sorted { $0.modified > $1.modified }
    }

    @discardableResult
    static func importDocument(from source: URL) throws -> URL {
        guard source.pathExtension.lowercased() == "pdf" else {
            throw DocumentStoreError.invalidDocumentType
        }
        let isScoped = source.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                source.stopAccessingSecurityScopedResource()
            }
        }
        let destination = uniqueURL(named: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: destination)
        notifyChange()
        return destination
    }

    static func uniqueURL(named fileName: String) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = documentsDirectory.appendingPathComponent(fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = documentsDirectory.appendingPathComponent("\(base) \(index).\(ext)")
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
        var names = UserDefaults.standard.stringArray(forKey: key) ?? []
        names.removeAll { $0 == url.lastPathComponent }
        names.insert(url.lastPathComponent, at: 0)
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
