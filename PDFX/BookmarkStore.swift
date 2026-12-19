import Foundation

enum BookmarkStore {
    private static func key(for url: URL) -> String {
        "pdfx.bookmarks.\(url.lastPathComponent)"
    }

    static func bookmarks(for url: URL) -> [Int] {
        UserDefaults.standard.array(forKey: key(for: url)) as? [Int] ?? []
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
}
