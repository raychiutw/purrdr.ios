import Foundation
import PurrdrCore

extension RelayBindingModel {
    /// 回前景重讀後台的最短間隔。
    public static let foregroundRefreshInterval: TimeInterval = 60

    /// 回前景時重讀綁定(一分鐘最多一次,不必先開帳號頁),有權杖且打包版較新就自動更新。
    public func refreshOnForeground(for member: Member?) async {
        guard let member else { return }
        if memberID == member.id, hasLoaded,
           let lastForegroundRead, now().timeIntervalSince(lastForegroundRead) < Self.foregroundRefreshInterval { return }
        lastForegroundRead = now()
        await load(for: member)
        await updateIfBundleIsNewer()
    }

    /// 領中繼憑證時後台標註需要更新(`RelayTicketGrant.updateRequired`):記下來讓畫面提示,有權杖就趁機更新(沿用回前景的一分鐘間隔)。
    public func noteTicketUpdateRequired(for member: Member?) async {
        guard let member else { return }
        if member.id != memberID { await load(for: member) }
        ticketReportedUpdateRequired = true
        await refreshOnForeground(for: member)
    }

    /// 有權杖、沒有進行中或待使用者回答的操作、也沒有半途輸入的權杖,而且打包版比已部署的新才更新;從不往舊版或同版部署。
    private func updateIfBundleIsNewer() async {
        guard hasStoredToken, trimmedInput.isEmpty, let artifact, let deployed = binding?.relayVersion else { return }
        let mayRun: Bool = switch phase {
        case .idle, .done: true
        case .problem(let problem): problem.canRetry
        case .deploying, .chooseAccount, .confirmSwitch, .unbound: false
        }
        guard mayRun, RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: artifact.version, deployedVersion: deployed) else { return }
        await deploy(isAutomatic: true)
    }
}
