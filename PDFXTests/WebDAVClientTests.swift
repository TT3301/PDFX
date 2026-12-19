import XCTest
@testable import PDFX

final class WebDAVClientTests: XCTestCase {
    private func makeClient(baseURL: String = "https://example.com/dav") -> WebDAVClient {
        let account = WebDAVAccount(name: "Test", baseURL: baseURL, username: "user")
        return WebDAVClient(account: account, password: "secret")
    }

    func testXMLParserParsesMultiStatus() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/dav/</d:href>
            <d:propstat>
              <d:prop>
                <d:displayname>Documents</d:displayname>
                <d:resourcetype><d:collection/></d:resourcetype>
              </d:prop>
              <d:status>HTTP/1.1 200 OK</d:status>
            </d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/%E4%B8%AD%E6%96%87%20file.pdf</d:href>
            <d:propstat>
              <d:prop>
                <d:resourcetype/>
                <d:getcontentlength>12345</d:getcontentlength>
                <d:getlastmodified>Mon, 01 Jan 2024 12:00:00 GMT</d:getlastmodified>
              </d:prop>
              <d:status>HTTP/1.1 200 OK</d:status>
            </d:propstat>
          </d:response>
        </d:multistatus>
        """
        let entries = WebDAVXMLParser().parse(Data(xml.utf8))
        XCTAssertEqual(entries.count, 2)

        XCTAssertEqual(entries[0].href, "/dav/")
        XCTAssertEqual(entries[0].name, "Documents")
        XCTAssertTrue(entries[0].isCollection)
        XCTAssertNil(entries[0].size)

        XCTAssertEqual(entries[1].href, "/dav/%E4%B8%AD%E6%96%87%20file.pdf")
        XCTAssertEqual(entries[1].name, "中文 file.pdf")
        XCTAssertFalse(entries[1].isCollection)
        XCTAssertEqual(entries[1].size, 12345)
        XCTAssertEqual(entries[1].modified?.timeIntervalSince1970 ?? 0, 1_704_110_400, accuracy: 0.001)
    }

    func testNormalizedPathHandlesTrailingSlashAndPercentEncoding() throws {
        XCTAssertEqual(WebDAVClient.normalizedPath(of: try XCTUnwrap(URL(string: "https://example.com/dav/"))), "/dav")
        XCTAssertEqual(WebDAVClient.normalizedPath(of: try XCTUnwrap(URL(string: "https://example.com/dav"))), "/dav")
        XCTAssertEqual(
            WebDAVClient.normalizedPath(of: try XCTUnwrap(URL(string: "https://example.com/dav/%E4%B8%AD%E6%96%87/"))),
            "/dav/中文"
        )
        XCTAssertEqual(WebDAVClient.normalizedPath(of: try XCTUnwrap(URL(string: "https://example.com/"))), "/")
        XCTAssertEqual(WebDAVClient.normalizedPath(of: try XCTUnwrap(URL(string: "https://example.com///"))), "/")
    }

    func testChildHrefEncodesSingleSegment() {
        let client = makeClient()
        XCTAssertEqual(client.childHref(of: "/dav/", name: "a b.pdf"), "/dav/a%20b.pdf")
        XCTAssertEqual(client.childHref(of: "/dav/", name: "中文.pdf"), "/dav/%E4%B8%AD%E6%96%87.pdf")
        XCTAssertEqual(client.childHref(of: "/dav/", name: "a/b.pdf"), "/dav/a%2Fb.pdf")
        XCTAssertEqual(client.childHref(of: "/dav/sub", name: "x.pdf"), "/dav/sub/x.pdf")
        XCTAssertEqual(client.childHref(of: "/dav/", name: "a#b?c.pdf"), "/dav/a%23b%3Fc.pdf")
        XCTAssertEqual(client.childHref(of: nil, name: "x.pdf"), "https://example.com/dav/x.pdf")
    }
}
