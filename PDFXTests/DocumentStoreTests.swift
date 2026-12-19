import XCTest
@testable import PDFX

final class DocumentStoreTests: XCTestCase {
    private var createdURLs: [URL] = []
    private var originalRecents: [String]?

    override func setUp() {
        super.setUp()
        originalRecents = UserDefaults.standard.stringArray(forKey: "pdfx.recentDocuments")
    }

    override func tearDown() {
        for url in createdURLs {
            BookmarkStore.remove(for: url)
        }
        for url in createdURLs.reversed() {
            try? FileManager.default.removeItem(at: url)
        }
        if let originalRecents {
            UserDefaults.standard.set(originalRecents, forKey: "pdfx.recentDocuments")
        } else {
            UserDefaults.standard.removeObject(forKey: "pdfx.recentDocuments")
        }
        createdURLs.removeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeLibraryFolder() throws -> URL {
        let url = try DocumentStore.createFolder(named: "PDFXTests-\(UUID().uuidString)")
        createdURLs.append(url)
        return url
    }

    private func writePDF(named name: String, in directory: URL, content: String = "pdf") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        createdURLs.append(url)
        return url
    }

    private func assertInvalidName(
        _ expression: @autoclosure () throws -> Any,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), message, file: file, line: line) { error in
            guard case DocumentStoreError.invalidName = error else {
                XCTFail("expected invalidName, got \(error)", file: file, line: line)
                return
            }
        }
    }

    // MARK: - Name validation

    func testCreateFolderRejectsInvalidNames() {
        for name in ["../x", "a/b", "a\\b", ".hidden", "", "   ", "a..b"] {
            assertInvalidName(try DocumentStore.createFolder(named: name), "name: \(name)")
        }
    }

    func testRenameRejectsInvalidNames() throws {
        let folder = try makeLibraryFolder()
        let file = try writePDF(named: "doc.pdf", in: folder)
        for name in ["../x", "a/b", "a\\b", ".hidden", "", "a..b"] {
            assertInvalidName(try DocumentStore.rename(file, to: name), "name: \(name)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testRenameFolderRejectsInvalidNames() throws {
        let folder = try makeLibraryFolder()
        for name in ["../x", "a/b", "a\\b", ".hidden", "", "a..b"] {
            assertInvalidName(try DocumentStore.renameFolder(folder, to: name), "name: \(name)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testCreateFolderCreatesDirectoryAndRejectsDuplicates() throws {
        let folder = try makeLibraryFolder()
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertThrowsError(try DocumentStore.createFolder(named: folder.lastPathComponent)) { error in
            guard case DocumentStoreError.alreadyExists(_) = error else {
                return XCTFail("expected alreadyExists, got \(error)")
            }
        }
    }

    // MARK: - uniqueURL / duplicate / move

    func testUniqueURLDeduplicates() throws {
        let folder = try makeLibraryFolder()
        let first = try writePDF(named: "a.pdf", in: folder)
        let second = DocumentStore.uniqueURL(named: "a.pdf", in: folder)
        XCTAssertEqual(second.lastPathComponent, "a 2.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        _ = try writePDF(named: "a 2.pdf", in: folder)
        let third = DocumentStore.uniqueURL(named: "a.pdf", in: folder)
        XCTAssertEqual(third.lastPathComponent, "a 3.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
    }

    func testDuplicateStaysInOriginalDirectory() throws {
        let folder = try makeLibraryFolder()
        let file = try writePDF(named: "report.pdf", in: folder, content: "original")
        let copy = try DocumentStore.duplicate(file)
        createdURLs.append(copy)
        XCTAssertEqual(copy.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path)
        XCTAssertEqual(copy.lastPathComponent, "report 副本.pdf")
        XCTAssertEqual(try Data(contentsOf: copy), Data("original".utf8))
    }

    func testMoveDocumentAvoidsOverwriteAndMigratesRecords() throws {
        let sourceFolder = try makeLibraryFolder()
        let targetFolder = try makeLibraryFolder()
        let moving = try writePDF(named: "same.pdf", in: sourceFolder, content: "moving")
        let existing = try writePDF(named: "same.pdf", in: targetFolder, content: "existing")

        BookmarkStore.toggle(page: 2, for: moving)
        RecentStore.mark(moving)

        let moved = try DocumentStore.moveDocument(moving, to: targetFolder)
        createdURLs.append(moved)

        XCTAssertEqual(moved.lastPathComponent, "same 2.pdf")
        XCTAssertEqual(moved.deletingLastPathComponent().standardizedFileURL.path, targetFolder.standardizedFileURL.path)
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(BookmarkStore.bookmarks(for: moved), [2])
        XCTAssertEqual(BookmarkStore.bookmarks(for: existing), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: moving.path))

        let recentPaths = RecentStore.items(limit: 20).map { $0.url.standardizedFileURL.path }
        XCTAssertTrue(recentPaths.contains(moved.standardizedFileURL.path))
        XCTAssertFalse(recentPaths.contains(moving.standardizedFileURL.path))
    }

    // MARK: - Bookmarks and recents

    func testBookmarkKeysIsolateSameNamedFiles() throws {
        let folderA = try makeLibraryFolder()
        let folderB = try makeLibraryFolder()
        let fileA = try writePDF(named: "same.pdf", in: folderA)
        let fileB = try writePDF(named: "same.pdf", in: folderB)

        BookmarkStore.toggle(page: 1, for: fileA)
        BookmarkStore.toggle(page: 4, for: fileB)
        XCTAssertEqual(BookmarkStore.bookmarks(for: fileA), [1])
        XCTAssertEqual(BookmarkStore.bookmarks(for: fileB), [4])
        XCTAssertNotEqual(BookmarkStore.key(for: fileA), BookmarkStore.key(for: fileB))

        // Files outside the library use their normalized absolute path as key.
        let externalDirA = TestSupport.makeTempDirectory(prefix: "PDFXExternal")
        let externalDirB = TestSupport.makeTempDirectory(prefix: "PDFXExternal")
        defer {
            try? FileManager.default.removeItem(at: externalDirA)
            try? FileManager.default.removeItem(at: externalDirB)
        }
        let externalA = externalDirA.appendingPathComponent("a.pdf")
        let externalB = externalDirB.appendingPathComponent("a.pdf")
        BookmarkStore.toggle(page: 7, for: externalA)
        XCTAssertEqual(BookmarkStore.bookmarks(for: externalA), [7])
        XCTAssertEqual(BookmarkStore.bookmarks(for: externalB), [])
        XCTAssertNotEqual(BookmarkStore.key(for: externalA), BookmarkStore.key(for: externalB))
        BookmarkStore.remove(for: externalA)
        BookmarkStore.remove(for: externalB)
    }

    func testRenameMigratesBookmarksAndRecents() throws {
        let folder = try makeLibraryFolder()
        let file = try writePDF(named: "old.pdf", in: folder)
        BookmarkStore.toggle(page: 3, for: file)
        RecentStore.mark(file)

        let renamed = try DocumentStore.rename(file, to: "new")
        createdURLs.append(renamed)

        XCTAssertEqual(renamed.lastPathComponent, "new.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(BookmarkStore.bookmarks(for: renamed), [3])
        XCTAssertEqual(BookmarkStore.bookmarks(for: file), [])

        let recentPaths = RecentStore.items(limit: 20).map { $0.url.standardizedFileURL.path }
        XCTAssertTrue(recentPaths.contains(renamed.standardizedFileURL.path))
        XCTAssertFalse(recentPaths.contains(file.standardizedFileURL.path))
    }

    func testRenameFolderMigratesNestedBookmarksAndRecents() throws {
        let folder = try makeLibraryFolder()
        let nested = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = try writePDF(named: "nested.pdf", in: nested)
        BookmarkStore.toggle(page: 5, for: file)
        RecentStore.mark(file)

        let renamedFolder = try DocumentStore.renameFolder(folder, to: "Renamed-\(UUID().uuidString)")
        createdURLs.append(renamedFolder)
        let movedFile = renamedFolder.appendingPathComponent("sub").appendingPathComponent("nested.pdf")
        createdURLs.append(movedFile)

        XCTAssertTrue(FileManager.default.fileExists(atPath: movedFile.path))
        XCTAssertEqual(BookmarkStore.bookmarks(for: movedFile), [5])
        XCTAssertEqual(BookmarkStore.bookmarks(for: file), [])

        let recentPaths = RecentStore.items(limit: 20).map { $0.url.standardizedFileURL.path }
        XCTAssertTrue(recentPaths.contains(movedFile.standardizedFileURL.path))
        XCTAssertFalse(recentPaths.contains(file.standardizedFileURL.path))
    }

    func testLegacyBookmarkKeyMigratesOnce() throws {
        let folder = try makeLibraryFolder()
        let fileName = "legacy-\(UUID().uuidString).pdf"
        let file = try writePDF(named: fileName, in: folder)
        let legacyKey = "pdfx.bookmarks.\(fileName)"
        UserDefaults.standard.set([6, 8], forKey: legacyKey)

        XCTAssertEqual(BookmarkStore.bookmarks(for: file), [6, 8])
        XCTAssertNil(UserDefaults.standard.array(forKey: legacyKey))
        XCTAssertNotNil(UserDefaults.standard.array(forKey: BookmarkStore.key(for: file)))
        XCTAssertEqual(BookmarkStore.bookmarks(for: file), [6, 8])
        UserDefaults.standard.removeObject(forKey: legacyKey)
    }
}
