import Foundation

enum BookmarkStore {
    private static let legacyPrefix = "pdfx.bookmarks."
    private static let v2Prefix = "pdfx.bookmarks.v2."

    /// Library files are keyed by their path relative to the documents
    /// directory so two same-named files never share bookmarks; files outside
    /// the library (e.g. WebDAV cache) fall back to the absolute path.
    static func key(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let base = DocumentStore.documentsDirectory.standardizedFileURL.path
        if path.hasPrefix(base + "/") {
            return v2Prefix + "rel." + String(path.dropFirst(base.count + 1))
        }
        return v2Prefix + "abs." + path
    }

    private static func legacyKey(for url: URL) -> String {
        legacyPrefix + url.lastPathComponent
    }

    static func bookmarks(for url: URL) -> [Int] {
        let defaults = UserDefaults.standard
        let storageKey = key(for: url)
        if let stored = defaults.array(forKey: storageKey) as? [Int] {
            return stored
        }
        // One-time migration of the old lastPathComponent-based keys.
        let legacy = legacyKey(for: url)
        if let migrated = defaults.array(forKey: legacy) as? [Int] {
            defaults.set(migrated, forKey: storageKey)
            defaults.removeObject(forKey: legacy)
            return migrated
        }
        return []
    }

    @discardableResult
    static func toggle(page: Int, for url: URL) -> [Int] {
        var pages = bookmarks(for: url)
        if let index = pages.firstIndex(of: page) {
            pages.remove(at: index)
        } else {
            pages.append(page)
            pages.sort()
        }
        UserDefaults.standard.set(pages, forKey: key(for: url))
        return pages
    }

    static func remove(page: Int, for url: URL) -> [Int] {
        var pages = bookmarks(for: url)
        pages.removeAll { $0 == page }
        UserDefaults.standard.set(pages, forKey: key(for: url))
        return pages
    }

    /// Persists a filtered bookmark list after page deletions.
    static func replace(_ pages: [Int], for url: URL) {
        UserDefaults.standard.set(pages, forKey: key(for: url))
    }

    static func move(from oldURL: URL, to newURL: URL) {
        let defaults = UserDefaults.standard
        let pages = bookmarks(for: oldURL)
        defaults.removeObject(forKey: key(for: oldURL))
        defaults.removeObject(forKey: legacyKey(for: oldURL))
        let destinationKey = key(for: newURL)
        if pages.isEmpty {
            defaults.removeObject(forKey: destinationKey)
        } else {
            defaults.set(pages, forKey: destinationKey)
        }
    }

    static func remove(for url: URL) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: key(for: url))
        defaults.removeObject(forKey: legacyKey(for: url))
    }
}
