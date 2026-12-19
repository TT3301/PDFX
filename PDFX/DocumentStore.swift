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

    /// Folder and file names become path components, so reject anything that
    /// could traverse directories or hide entries.
    private static func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              !trimmed.hasPrefix(".") else {
            throw DocumentStoreError.invalidName
        }
        return trimmed
    }

    static func listDocuments() -> [DocumentItem] {
        listDocuments(in: documentsDirectory)
    }

    /// Every PDF in the library, including files nested in folders.
    static func listAllDocuments() -> [DocumentItem] {
        pdfURLs(in: documentsDirectory)
            .map { DocumentItem(url: $0) }
            .sorted { $0.modified > $1.modified }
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
        let trimmed = try validatedName(name)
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

    @discardableResult
    static func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmed = try validatedName(newName)
        let fileName = trimmed.lowercased().hasSuffix(".pdf") ? trimmed : "\(trimmed).pdf"
        let destination = url.deletingLastPathComponent().appendingPathComponent(fileName)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DocumentStoreError.alreadyExists(fileName)
        }
        try FileManager.default.moveItem(at: url, to: destination)
        migrateRecords(from: url, to: destination)
        notifyChange()
        return destination
    }

    @discardableResult
    static func renameFolder(_ folder: URL, to newName: String) throws -> URL {
        let trimmed = try validatedName(newName)
        let destination = folder.deletingLastPathComponent()
            .appendingPathComponent(trimmed, isDirectory: true)
        guard destination.standardizedFileURL != folder.standardizedFileURL else { return folder }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DocumentStoreError.alreadyExists(trimmed)
        }
        // Record the contained files before the move so their bookmark and
        // recent keys can follow the folder's new location.
        let contained = pdfURLs(in: folder)
        try FileManager.default.moveItem(at: folder, to: destination)
        let oldPrefix = folder.standardizedFileURL.path
        for file in contained {
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(oldPrefix + "/") else { continue }
            let relative = String(path.dropFirst(oldPrefix.count + 1))
            migrateRecords(from: file, to: destination.appendingPathComponent(relative))
        }
        notifyChange()
        return destination
    }

    @discardableResult
    static func moveDocument(_ url: URL, to directory: URL) throws -> URL {
        let sourceDirectory = url.deletingLastPathComponent().standardizedFileURL
        guard sourceDirectory != directory.standardizedFileURL else { return url }
        // uniqueURL keeps a same-named file in the destination intact.
        let destination = uniqueURL(named: url.lastPathComponent, in: directory)
        try FileManager.default.moveItem(at: url, to: destination)
        migrateRecords(from: url, to: destination)
        notifyChange()
        return destination
    }

    static func duplicate(_ url: URL) throws -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let destination = uniqueURL(named: "\(base) 副本.pdf", in: url.deletingLastPathComponent())
        try FileManager.default.copyItem(at: url, to: destination)
        notifyChange()
        return destination
    }

    static func delete(_ url: URL) throws {
        let contained = isDirectory(url) ? pdfURLs(in: url) : [url]
        try FileManager.default.removeItem(at: url)
        for file in contained {
            BookmarkStore.remove(for: file)
            RecentStore.remove(file)
        }
        notifyChange()
    }

    static func notifyChange() {
        NotificationCenter.default.post(name: .pdfxLibraryDidChange, object: nil)
    }

    private static func migrateRecords(from oldURL: URL, to newURL: URL) {
        BookmarkStore.move(from: oldURL, to: newURL)
        RecentStore.move(from: oldURL, to: newURL)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func pdfURLs(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension.lowercased() == "pdf" }
    }
}

enum RecentStore {
    private static let key = "pdfx.recentDocuments"

    static func mark(_ url: URL) {
        // Only library files belong in recents; WebDAV cache files live outside it.
        guard let relative = relativePath(for: url) else { return }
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

    /// Rewrites stored relative paths after a rename or move. Works for both
    /// a single file and a whole folder prefix.
    static func move(from oldURL: URL, to newURL: URL) {
        guard let oldRelative = relativePath(for: oldURL),
              let newRelative = relativePath(for: newURL) else { return }
        let defaults = UserDefaults.standard
        guard let names = defaults.stringArray(forKey: key), !names.isEmpty else { return }
        var changed = false
        let updated = names.map { name -> String in
            if name == oldRelative {
                changed = true
                return newRelative
            }
            if name.hasPrefix(oldRelative + "/") {
                changed = true
                return newRelative + String(name.dropFirst(oldRelative.count))
            }
            return name
        }
        if changed {
            defaults.set(updated, forKey: key)
        }
    }

    static func remove(_ url: URL) {
        guard let relative = relativePath(for: url) else { return }
        let defaults = UserDefaults.standard
        guard let names = defaults.stringArray(forKey: key), !names.isEmpty else { return }
        let filtered = names.filter { $0 != relative && !$0.hasPrefix(relative + "/") }
        if filtered.count != names.count {
            defaults.set(filtered, forKey: key)
        }
    }

    static func relativePath(for url: URL) -> String? {
        let base = DocumentStore.documentsDirectory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { return nil }
        return String(path.dropFirst(base.count + 1))
    }
}
