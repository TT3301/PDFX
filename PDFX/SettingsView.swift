import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("存储") {
                    NavigationLink {
                        WebDAVAccountsView()
                    } label: {
                        Label("WebDAV 服务器", systemImage: "externaldrive")
                    }
                }

                Section("关于") {
                    LabeledContent("版本", value: Self.version)
                    Text("PDFX 将文档保存在本机。无账号、无订阅、无第三方云盘。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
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
