import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 主機首頁「主機服務」區裡「已配對裝置」展開後的列(#291、#742):列出連線配對的裝置，滑動或長按撤銷別支裝置(先確認)。
/// 移除主機只剩首頁最底的一個入口,這裡不再有「這支裝置」的移除。只有 HTTPS 主機有(`HTTPSHostConnection` 實作 `PairedDevicesManaging`)。
struct PairedDevicesRows: View {
    let model: PairedDevicesModel

    var body: some View {
        Group {
            content
            if model.hasPossibleOrphan {
                Text("After merging, an old entry may still be listed here. If the same device shows up twice, revoke the older one.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("pairedDevices.possibleOrphan")
            }
            if model.isReadOnly {
                Text("This device is paired read-only, so it can’t revoke devices.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            // 整頁第一次載入:骨架(#626)。
            RowsSkeleton(identifier: "pairedDevices.loading")
        case .failed(let message):
            ErrorLabel(message.text, area: "PairedDevicesSection", error: message.descriptor)
                .accessibilityIdentifier("pairedDevices.error")
        case .loaded(let devices):
            if let error = model.revocationError {
                ErrorLabel(error.text, area: "PairedDevicesSection", error: error.descriptor)
                    .accessibilityIdentifier("pairedDevices.revokeError")
            }
            ForEach(devices) { device in
                row(device)
            }
        }
    }

    private func row(_ device: PairedDeviceRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: device.name)
            Text(detail(device))
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
            // 舊主機不知道連線狀況時不顯示(不說「未連線」)。
            if let connection = PairedDeviceConnection.text(for: device.connectedTransports) {
                Text(connection)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("pairedDevices.connection.\(device.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            if model.revokingID == device.id { ProgressView() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pairedDevices.row.\(device.id)")
        // confirmationDialog:anchor 撤銷由列的滑動或長按選單觸發,對話框錨定在那一列
        .confirmationDialog(
            Text("Revoke “\(device.name)”?"),
            isPresented: Binding(
                get: { model.confirmingRevocation?.id == device.id },
                set: { if !$0, model.confirmingRevocation?.id == device.id { model.cancelRevocation() } }),
            titleVisibility: .visible
        ) {
            // dialogTask:exempt 撤銷的對象由參數 device 帶著,confirmRevocation 不讀對話框會收掉的 confirmingRevocation(#1002) test:confirmAfterDialogDismissedStillRevokes
            Button("Revoke", role: .destructive) { Task { await model.confirmRevocation(of: device) } }
                .accessibilityIdentifier("pairedDevices.confirmRevoke")
            Button("Cancel", role: .cancel) { model.cancelRevocation() }
        } message: {
            Text("That device can’t connect to this host until it’s paired again.")
        }
        .swipeActions {
            // 不用 destructive role:確認前列不該被移走(同主機清單的滑動刪除)。
            if model.canRevoke(device) {
                Button("Revoke", systemImage: "xmark.circle") { model.requestRevocation(of: device) }
                    .redSwipeAction()
            }
        }
        .contextMenu {
            if model.canRevoke(device) {
                Button("Revoke…", systemImage: "xmark.circle", role: .destructive) { model.requestRevocation(of: device) }
            }
        }
        .accessibilityActions {
            if model.canRevoke(device) {
                Button("Revoke") { model.requestRevocation(of: device) }
            }
        }
    }

    /// 「這支裝置 · 唯讀 · 配對於 …」。
    private func detail(_ device: PairedDeviceRecord) -> String {
        var parts: [String] = []
        if device.isCurrentDevice { parts.append(String(localized: "This Device")) }
        if device.isReadOnly { parts.append(String(localized: "Read-Only")) }
        parts.append(String(localized: "Paired \(device.pairedAt.formatted(date: .abbreviated, time: .omitted))"))
        return parts.joined(separator: " · ")
    }

}

/// 已配對裝置列「目前連線」那一行的文字(#1221)。`https` 不說成 Tailscale:舊版 SSH 橋接連到新主機也會被主機標成 https。
package enum PairedDeviceConnection {
    /// `nil`(舊主機不知道)回 `nil`、不顯示;空陣列說目前沒有連線;多條全部列出。
    package static func text(for transports: [ConnectedTransport]?) -> String? {
        guard let transports else { return nil }
        guard !transports.isEmpty else { return String(localized: "Not connected right now") }
        let names = transports.map(name).joined(separator: ", ")
        return String(localized: "Connected now: \(names)")
    }

    private static func name(_ transport: ConnectedTransport) -> String {
        switch transport {
        case .https: String(localized: "HTTPS")
        case .ssh: String(localized: "SSH")
        case .relay: String(localized: "Relay")
        case .unknown(let raw): raw
        }
    }
}
