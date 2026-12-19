import CryptoKit
import Foundation
import Security

final class WebDAVClient: @unchecked Sendable {
    let account: WebDAVAccount
    private let session: URLSession
    // URLSession retains its delegate until invalidated. The delegate stores only
    // value-type credentials, so it never keeps the client itself alive.
    private let sessionDelegate: WebDAVSessionDelegate

    init(account: WebDAVAccount, password: String) {
        self.account = account
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        configuration.waitsForConnectivity = false
        let delegate = WebDAVSessionDelegate(account: account, password: password)
        sessionDelegate = delegate
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        // Invalidate explicitly so the session releases its delegate and work queue.
        session.finishTasksAndInvalidate()
    }

    private var baseURL: URL? {
        guard let url = URL(string: account.baseURL) else { return nil }
        if url.absoluteString.hasSuffix("/") {
            return url
        }
        return URL(string: url.absoluteString + "/")
    }

    func url(for href: String?) -> URL? {
        guard let href, !href.isEmpty else { return baseURL }
        if let url = URL(string: href), url.scheme != nil {
            return url
        }
        guard let baseURL else { return nil }
        return URL(string: href, relativeTo: baseURL)?.absoluteURL
    }

    /// Allowed characters for a single path segment: `urlPathAllowed` minus `/`,
    /// so file names with spaces, CJK characters or `#?%` stay one segment.
    private static let urlPathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/")
        return set
    }()

    func childHref(of href: String?, name: String) -> String {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: Self.urlPathSegmentAllowed) ?? name
        let parentHref: String
        if let href, !href.isEmpty {
            parentHref = href
        } else if let baseURL = self.baseURL {
            // Root listings pass `href == nil`; build from baseURL so sub-path
            // deployments (e.g. https://host/dav/) keep their prefix.
            parentHref = baseURL.absoluteString
        } else {
            return encoded
        }
        return parentHref.hasSuffix("/") ? parentHref + encoded : parentHref + "/" + encoded
    }

    /// Canonical path used to recognise the collection's own PROPFIND entry.
    static func normalizedPath(of url: URL) -> String {
        let decoded = url.path.removingPercentEncoding ?? url.path
        var path = decoded
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    func list(path: String?) async throws -> [WebDAVEntry] {
        guard let url = url(for: path) else { throw WebDAVError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.propfindBody.utf8)
        let (data, response) = try await perform(request)
        try check(response, data: data)
        let parser = WebDAVXMLParser()
        return parser.parse(data)
    }

    func download(href: String) async throws -> Data {
        guard let url = url(for: href) else { throw WebDAVError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await perform(request)
        try check(response, data: data)
        return data
    }

    func upload(data: Data, to href: String) async throws {
        guard let url = url(for: href) else { throw WebDAVError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/pdf", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (responseData, response) = try await perform(request)
        try check(response, data: responseData)
    }

    func delete(href: String) async throws {
        guard let url = url(for: href) else { throw WebDAVError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try check(response, data: data)
    }

    func makeCollection(href: String) async throws {
        guard let url = url(for: href) else { throw WebDAVError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "MKCOL"
        let (data, response) = try await perform(request)
        try check(response, data: data)
    }

    func move(from sourceHref: String, to destinationHref: String) async throws {
        try await copyOrMove(method: "MOVE", from: sourceHref, to: destinationHref)
    }

    func copy(from sourceHref: String, to destinationHref: String) async throws {
        try await copyOrMove(method: "COPY", from: sourceHref, to: destinationHref)
    }

    private func copyOrMove(method: String, from sourceHref: String, to destinationHref: String) async throws {
        guard let sourceURL = url(for: sourceHref), let destinationURL = url(for: destinationHref) else {
            throw WebDAVError.invalidURL
        }
        var request = URLRequest(url: sourceURL)
        request.httpMethod = method
        request.setValue(destinationURL.absoluteString, forHTTPHeaderField: "Destination")
        request.setValue("T", forHTTPHeaderField: "Overwrite")
        let (data, response) = try await perform(request)
        try check(response, data: data)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? ""
            throw WebDAVError.http(http.statusCode, message)
        }
    }

    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return nil
        }
        let data = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func normalized(_ fingerprint: String) -> String {
        fingerprint
            .lowercased()
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static let propfindBody = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:">
      <d:prop>
        <d:displayname/>
        <d:resourcetype/>
        <d:getcontentlength/>
        <d:getlastmodified/>
      </d:prop>
    </d:propfind>
    """
}

/// URLSession delegate kept separate from `WebDAVClient` so the session's strong
/// reference to its delegate never forms a retain cycle with the client.
final class WebDAVSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let account: WebDAVAccount
    private let password: String

    init(account: WebDAVAccount, password: String) {
        self.account = account
        self.password = password
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            // A server that keeps challenging would otherwise make URLSession
            // retry the same wrong credentials forever; cancel after the first failure.
            if challenge.previousFailureCount > 0 {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            let credential = URLCredential(user: account.username, password: password, persistence: .forSession)
            completionHandler(.useCredential, credential)
            return
        }
        if method == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust {
            if account.allowSelfSigned,
               let actual = WebDAVClient.fingerprint(of: trust),
               !account.certificateFingerprint.isEmpty,
               actual == WebDAVClient.normalized(account.certificateFingerprint) {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

private final class WebDAVXMLParser: NSObject, XMLParserDelegate {
    private var entries: [WebDAVEntry] = []
    private var href = ""
    private var displayName = ""
    private var isCollection = false
    private var size: Int64?
    private var modified: Date?
    private var text = ""
    private var inResponse = false

    func parse(_ data: Data) -> [WebDAVEntry] {
        entries = []
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        text = ""
        switch name {
        case "response":
            inResponse = true
            href = ""
            displayName = ""
            isCollection = false
            size = nil
            modified = nil
        case "collection":
            if inResponse { isCollection = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inResponse {
            switch name {
            case "href":
                href = value
            case "displayname":
                displayName = value
            case "getcontentlength":
                size = Int64(value)
            case "getlastmodified":
                modified = WebDAVDateParser.parse(value)
            case "response":
                if !href.isEmpty {
                    let fallbackName = href.removingPercentEncoding?
                        .split(separator: "/").last.map(String.init) ?? href
                    let finalName = displayName.isEmpty ? fallbackName : displayName
                    entries.append(WebDAVEntry(
                        href: href,
                        name: finalName,
                        isCollection: isCollection,
                        size: size,
                        modified: modified
                    ))
                }
                inResponse = false
            default:
                break
            }
        }
        text = ""
    }
}

enum WebDAVDateParser {
    static func parse(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) {
            return date
        }
        return ISO8601DateFormatter().date(from: value)
    }
}

final class CertificateProbe: NSObject, URLSessionDelegate, @unchecked Sendable {
    private var completion: ((String?) -> Void)?
    private var session: URLSession?
    private var finished = false

    func probe(url: URL, completion: @escaping (String?) -> Void) {
        self.completion = completion
        finished = false
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        session.dataTask(with: request) { [weak self] _, _, _ in
            self?.finish(nil)
        }.resume()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            let fingerprint = WebDAVClient.fingerprint(of: trust)
            completionHandler(.cancelAuthenticationChallenge, nil)
            finish(fingerprint)
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    private func finish(_ fingerprint: String?) {
        DispatchQueue.main.async {
            guard !self.finished else { return }
            self.finished = true
            self.session?.invalidateAndCancel()
            self.session = nil
            let callback = self.completion
            self.completion = nil
            callback?(fingerprint)
        }
    }
}
