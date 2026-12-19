import Combine
import Foundation

struct WebDAVAccount: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var baseURL: String
    var username: String
    var allowSelfSigned: Bool = false
    var certificateFingerprint: String = ""
}

struct WebDAVEntry: Identifiable, Hashable {
    let id = UUID()
    let href: String
    let name: String
    let isCollection: Bool
    let size: Int64?
    let modified: Date?
}

enum WebDAVError: LocalizedError {
    case invalidURL
    case invalidResponse
    case http(Int, String)
    case parseFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "WebDAV 地址无效。"
        case .invalidResponse:
            return "服务器返回了无法识别的响应。"
        case .http(let code, let message):
            let suffix = message.isEmpty ? "" : "：\(message)"
            return "HTTP \(code)\(suffix)"
        case .parseFailed:
            return "无法解析服务器返回的目录。"
        }
    }
}

@MainActor
final class WebDAVAccountStore: ObservableObject {
    static let shared = WebDAVAccountStore()
    @Published var accounts: [WebDAVAccount] = []
    private let key = "pdfx.webdav.accounts"

    init() {
        load()
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([WebDAVAccount].self, from: data) else {
            return
        }
        accounts = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func add(_ account: WebDAVAccount, password: String) {
        accounts.append(account)
        persist()
        try? KeychainStore.setPassword(password, account: account.id.uuidString)
    }

    func update(_ account: WebDAVAccount, password: String?) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index] = account
        persist()
        if let password {
            try? KeychainStore.setPassword(password, account: account.id.uuidString)
        }
    }

    func delete(_ account: WebDAVAccount) {
        accounts.removeAll { $0.id == account.id }
        persist()
        KeychainStore.deletePassword(account: account.id.uuidString)
    }

    func password(for account: WebDAVAccount) -> String {
        KeychainStore.password(account: account.id.uuidString) ?? ""
    }
}
