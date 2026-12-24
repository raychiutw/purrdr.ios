import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 允許的根目錄(#1137、spec #1131 故事 21、22):只看,手機不能改——要增減得在主機上做。
/// 給一步一步的動作與可拷貝的指令(範例指令由主機服務給,原樣顯示);檔案瀏覽走到範圍外時也從這裡說明。
struct AllowedFoldersView: View {
    let model: FolderBrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { content.listRow() }
                .appGroupedList()
                .navigationTitle(Text("Allowed Folders"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("files.allowed.done")
                    }
                }
                .task { await model.loadAllowedFolders() }
        }
        .accessibilityIdentifier("files.allowed")
    }

    @ViewBuilder
    private var content: some View {
        if let state = model.allowedFolders {
            switch state {
            case .loading:
                Section { loading }
            case .failed(let failure):
                Section {
                    ErrorLabel(failure.text, area: "FolderBrowser", error: failure.descriptor)
                    Button("Try Again") { Task { await model.loadAllowedFolders() } }
                        .listAction()
                        .accessibilityIdentifier("files.allowed.retry")
                }
            case .loaded(let roots):
                folders(roots.roots)
                addFolder(example: roots.addCommandExample)
            }
        } else {
            Section { loading }
        }
    }

    private var loading: some View {
        HStack {
            ProgressView()
            Text("Loading…")
                .foregroundStyle(.palette(.inkSecondary))
        }
        .accessibilityIdentifier("files.allowed.loading")
    }

    private func folders(_ roots: [HostFilesRoot]) -> some View {
        Section {
            if roots.isEmpty {
                Text("No folders are allowed yet.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("files.allowed.empty")
            } else {
                ForEach(roots, id: \.path) { root in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: root.path)
                            .textSelection(.enabled)
                        if root.isDefault {
                            Text("Home Folder")
                                .font(.subheadline)
                                .foregroundStyle(.palette(.inkSecondary))
                        }
                    }
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("files.allowed.root.\(root.path)")
                }
            }
        } header: {
            Text("Purrdr Can Manage Files In")
        }
    }

    private func addFolder(example: String) -> some View {
        Section {
            Text("1. Open a terminal on the host.")
            Text("2. Paste the command below. Put your folder where the example folder is.")
            Text(verbatim: example)
                .font(.purrdr(.command))
                .textSelection(.enabled)
                .accessibilityIdentifier("files.allowed.command")
            Button("Copy Command", systemImage: "document.on.document") { Clipboard.copy(example) }
                .listAction()
                .accessibilityIdentifier("files.allowed.copy")
        } header: {
            Text("Add a Folder")
        }
    }
}
