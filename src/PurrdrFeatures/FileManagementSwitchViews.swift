import PurrdrDesign
import SwiftUI

/// 主機頁「工具」區的檔案管理開關(#1136):預設關;第一次開啟先出同意畫面,同意前維持關閉。
/// UI 測試識別碼:開關 `hosts.tool.fileManagement`、同意畫面 `fileManagement.consent.*`。
struct FileManagementSwitchRow: View {
    let model: FileManagementSwitchModel

    var body: some View {
        Toggle(
            "File Management",
            isOn: Binding(get: { model.isOn }, set: { model.setOn($0) })
        )
        .accessibilityIdentifier("hosts.tool.fileManagement")
        .sheet(
            isPresented: Binding(get: { model.isAskingConsent }, set: { if !$0 { model.cancelConsent() } })
        ) {
            FileManagementConsentSheet(model: model)
                .interruptionTask()
        }
    }
}

/// 第一次開啟時說明這支裝置將能做什麼,同意前什麼都不開。「之後再說」被記住,開關維持關閉。
struct FileManagementConsentSheet: View {
    let model: FileManagementSwitchModel

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        Text("Turn this on to see and manage the files on this host from this device.")
                            .accessibilityIdentifier("fileManagement.consent.summary")
                    }
                    Section("This device will be able to") {
                        Label("Look through the folders you allow on the host", systemImage: "folder")
                        Label("Download and upload files", systemImage: "arrow.up.arrow.down")
                        if model.isReadOnly {
                            Label("This device can only look, so it can only browse and download.", systemImage: "eye")
                                .accessibilityIdentifier("fileManagement.consent.readOnly")
                        } else {
                            Label("Rename, move, copy and delete files", systemImage: "pencil")
                            Label("Deleted files are gone for good.", systemImage: "trash")
                        }
                        Label("Keys, passwords and other private files are never shown.", systemImage: "lock")
                    }
                    .accessibilityIdentifier("fileManagement.consent.abilities")
                    Section {
                        Button("Agree and Turn On") { model.confirmConsent() }
                            .listAction()
                            .accessibilityIdentifier("fileManagement.consent.agree")
                        Button("Not Now") { model.deferForLater() }
                            .listAction()
                            .accessibilityIdentifier("fileManagement.consent.later")
                    }
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle("Turn On File Management")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancelConsent() }
                        .accessibilityIdentifier("fileManagement.consent.cancel")
                }
            }
        }
        .appSheet(detents: [.medium, .large])
    }
}
