import SwiftUI

struct WebDAVAccountsView: View {
    var body: some View {
        ContentUnavailableView(
            "WebDAV",
            systemImage: "externaldrive",
            description: Text("Server configuration arrives in M7.")
        )
        .navigationTitle("WebDAV Servers")
    }
}
