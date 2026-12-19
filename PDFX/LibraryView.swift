import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @State private var documents: [URL] = []
    @State private var isImporting = false
    @State private var isShowingSettings = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List(documents, id: \.self) { url in
                NavigationLink(value: url) {
                    Label(url.lastPathComponent, systemImage: "doc.richtext")
                }
            }
            .overlay {
                if documents.isEmpty {
                    ContentUnavailableView(
                        "No PDFs Yet",
                        systemImage: "doc.richtext",
                        description: Text("Tap + to import a PDF from Files.")
                    )
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: URL.self) { url in
                PDFViewerView(url: url)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gear")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isImporting = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .alert("Import Failed", isPresented: isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .onAppear {
                reload()
            }
        }
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { importError != nil },
            set: { newValue in
                if !newValue {
                    importError = nil
                }
            }
        )
    }

    private func reload() {
        documents = DocumentStore.listDocuments()
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            for url in urls {
                try DocumentStore.importDocument(from: url)
            }
            reload()
        } catch {
            importError = error.localizedDescription
        }
    }
}
