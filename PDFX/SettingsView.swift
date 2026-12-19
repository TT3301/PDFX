import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Storage") {
                    NavigationLink {
                        WebDAVAccountsView()
                    } label: {
                        Label("WebDAV Servers", systemImage: "externaldrive")
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: Self.version)
                    Text("PDFX keeps documents on this device. No account, no subscription, no third-party cloud.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }
}
