import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 檔案頁的上傳與下載畫面(#1138):底部的進度列(取消)、經中繼傳大檔前的確認、下載完成後的分享 sheet,以及檔案列的「下載並分享」滑動動作。
/// 全部掛在 `FileTransferModel` 上,檔案頁只接一行 `.fileTransfer(_:)`。
extension View {
    /// 進度列、中繼額度確認與分享 sheet。
    func fileTransfer(_ transfer: FileTransferModel) -> some View {
        modifier(FileTransferModifier(transfer: transfer))
    }

    /// 檔案列往右滑的「下載並分享」(只有一般檔案、有下載能力時)。用滑動而不是長按選單:長按選單已被文字編輯等動作使用,兩個 `contextMenu` 不會合併。
    @ViewBuilder
    func fileDownloadAction(_ model: FolderBrowserModel, entry: FolderEntry) -> some View {
        if model.canDownload(entry) {
            swipeActions(edge: .leading) {
                Button("Download and Share", systemImage: "square.and.arrow.down") { model.startDownload(entry) }
                    .tint(AccentFillStyle())
                    .disabled(model.transfer.isBusy)
                    .accessibilityIdentifier("files.download.\(entry.name)")
            }
        } else {
            self
        }
    }
}

private struct FileTransferModifier: ViewModifier {
    @Bindable var transfer: FileTransferModel

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if let active = transfer.active {
                    FileTransferBar(active: active) { transfer.cancel() }
                }
            }
            // confirmationDialog:anchor 由背景的上傳或下載流程觸發(沒有可掛的按鈕),掛在整頁
            .confirmationDialog(
                Text("Use Cloudflare Quota?"),
                isPresented: Binding(
                    get: { transfer.confirmation != nil },
                    set: { if !$0 { transfer.declineRelayQuota() } }),
                titleVisibility: .visible, presenting: transfer.confirmation
            ) { _ in
                Button("Continue") { transfer.confirmRelayQuota() }
                    .accessibilityIdentifier("files.transfer.confirm")
                Button("Cancel", role: .cancel) {}
            } message: { confirmation in
                Text(Self.quotaMessage(confirmation))
            }
            .sheet(
                isPresented: Binding(
                    get: { transfer.shareFile != nil },
                    set: { if !$0 { transfer.shareFile = nil } })
            ) {
                if let file = transfer.shareFile { FileShareSheet(file: file).interruptionTask() }
            }
    }

    private static func quotaMessage(_ confirmation: FileTransferModel.Confirmation) -> LocalizedStringKey {
        let size = confirmation.size.formatted(.byteCount(style: .file))
        switch confirmation.direction {
        case .upload:
            return "“\(confirmation.name)” is \(size). Sending it through the relay uses part of your Cloudflare free quota."
        case .download:
            return "“\(confirmation.name)” is \(size). Downloading it through the relay uses part of your Cloudflare free quota."
        }
    }
}

/// 傳輸中:名稱、進度與取消。
private struct FileTransferBar: View {
    let active: FileTransferModel.Active
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let fraction = active.fraction {
                ProgressView(value: fraction)
                    .frame(maxWidth: 80)
            } else {
                ProgressView()
            }
            Text(title)
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Cancel", action: cancel)
                .accessibilityIdentifier("files.transfer.cancel")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("files.transfer.progress")
    }

    private var title: LocalizedStringKey {
        switch active.direction {
        case .upload: "Sending “\(active.name)”…"
        case .download: "Downloading “\(active.name)”…"
        }
    }
}

/// 下載好之後:一顆分享鈕(系統分享選單)。
private struct FileShareSheet: View {
    let file: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "doc")
                    .font(.largeTitle)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
                Text(verbatim: file.lastPathComponent)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .truncationMode(.middle)
                ShareLink(item: file) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .primaryInlineButton()
                .accessibilityIdentifier("files.share")
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .appSheet(detents: [.medium])
    }
}
