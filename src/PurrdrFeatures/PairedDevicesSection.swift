import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 主機首頁「主機服務」區裡「已配對裝置」展開後的列(#291、#742):列出連線配對的裝置，滑動或長按清除別支裝置的授權(先確認)。
/// 移除主機只剩首頁最底的一個入口,這裡不再有「這支裝置」的移除。只有 HTTPS 主機有(`HTTPSHostConnection` 實作 `PairedDevicesManaging`)。
struct PairedDevicesRows: View {
    let model: PairedDevicesModel

    var body: some View {
        Group {
            content
            if model.hasPossibleOrphan {
                Text("After merging, an old entry may still be listed here. If the same device shows up twice, clear the older one.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("pairedDevices.possibleOrphan")
            }
            if model.needsUpdateForLastConnection {
                Text("Update the host service to see when each device last connected.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("pairedDevices.updateHint")
            }
            if model.isReadOnly {
                Text("This device is paired read-only, so it can’t clear device authorizations.")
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
            if !model.isChoosing { PairedDeviceFailures(model: model) }
            ForEach(devices) { device in
                row(device)
            }
            if model.offersClearing {
                Button("Clear Device Authorizations…") { model.beginChoosing() }
                    .listAction()
                    .disabled(model.isRevoking)
                    .accessibilityIdentifier("pairedDevices.clear")
            }
        }
    }

    private func row(_ device: PairedDeviceRecord) -> some View {
        PairedDeviceSummary(device: device)
        .overlay(alignment: .trailing) {
            if model.revokingIDs.contains(device.id) { ProgressView() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pairedDevices.row.\(device.id)")
        // confirmationDialog:anchor 清除由列的滑動或長按選單觸發,對話框錨定在那一列
        .confirmationDialog(
            Text(PairedDeviceText.title(for: [device])),
            isPresented: Binding(
                get: { model.confirmation == .init(devices: [device], origin: .row) },
                set: { if !$0, model.confirmation == .init(devices: [device], origin: .row) { model.cancelRevocation() } }),
            titleVisibility: .visible
        ) {
            Button("Clear Authorization", systemImage: "trash", role: .destructive) { model.acceptRevocation() }
                .accessibilityIdentifier("pairedDevices.confirmRevoke")
            Button("Cancel", role: .cancel) { model.cancelRevocation() }
        } message: {
            Text(PairedDeviceText.message(for: [device]))
        }
        .swipeActions {
            // 不用 destructive role:確認前列不該被移走(同主機清單的滑動刪除)。
            if model.canRevoke(device) {
                Button("Clear Authorization", systemImage: "trash") { model.requestRevocation(of: device) }
                    .redSwipeAction()
            }
        }
        .contextMenu {
            if model.canRevoke(device) {
                Button("Clear Authorization…", systemImage: "trash", role: .destructive) { model.requestRevocation(of: device) }
            }
        }
        .accessibilityActions {
            if model.canRevoke(device) {
                Button("Clear Authorization") { model.requestRevocation(of: device) }
            }
        }
    }
}

struct PairedDeviceFailures: View {
    let model: PairedDevicesModel

    var body: some View {
        if let error = model.interruption?.error {
            ErrorLabel(error.text, area: "PairedDevicesSection", error: error.descriptor)
                .accessibilityIdentifier("pairedDevices.revokeStopped")
        }
        ForEach(model.failures) { failure in
            let error = failure.error
            ErrorLabel(error.text, area: "PairedDevicesSection", error: error.descriptor)
                .accessibilityIdentifier("pairedDevices.revokeError.\(failure.id)")
        }
    }
}

struct PairedDeviceSummary: View {
    let device: PairedDeviceRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: device.name)
                .foregroundStyle(.palette(.ink))
            ForEach(PairedDeviceText.lines(for: device), id: \.self) { line in
                Text(verbatim: line)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 已配對裝置列「連線狀態」那一行的文字(#1221)。`https` 不說成 Tailscale:舊版 SSH 橋接連到新主機也會被主機標成 https。
package enum PairedDeviceConnection {
    package static func text(for device: PairedDeviceRecord) -> String? {
        if let transports = device.connectedTransports, !transports.isEmpty {
            return String(localized: "Connected now: \(transports.map(name).joined(separator: ", "))")
        }
        switch device.lastConnection {
        case .at(let date): return String(localized: "Last connected \(date.formatted(date: .abbreviated, time: .shortened))")
        case .never: return String(localized: "Never connected")
        case .unknown: return device.connectedTransports == nil ? nil : String(localized: "Not connected right now")
        }
    }

    static func name(_ transport: ConnectedTransport) -> String {
        switch transport {
        case .https: String(localized: "HTTPS")
        case .ssh: String(localized: "SSH")
        case .relay: String(localized: "Relay Mode")
        case .unknown(let raw): raw
        }
    }
}
