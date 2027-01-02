import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrHTTPS

/// 移除主機服務(#885、spec #752 故事 26):入口顯示規則與確認文字。
enum HostServiceRemoval {
    enum Offer: Equatable {
        /// 不顯示入口(沒有安裝器、讀取中、沒有東西可移除)。
        case hidden
        case available
        /// 顯示但停用:唯讀裝置不能寫主機。
        case readOnly
    }

    /// 只有 SSH 主機(有安裝器)才給;已裝好、太舊、讀取失敗都可以移除(壞掉的更需要重來)。
    static func offer(content: HostServiceStatusModel.Content, hasInstaller: Bool, isReadOnly: Bool) -> Offer {
        guard hasInstaller else { return .hidden }
        switch content {
        case .loading, .notInstalled, .notInstalledCopy: return .hidden
        case .loaded, .outdated, .needsNewerHostService, .failed: return isReadOnly ? .readOnly : .available
        }
    }

    /// 確認文字:移除後這台主機在 app 裡無法使用,可重新安裝;有 Agent 工作中先告知。
    static func message(workingAgents: Int) -> String {
        let base = String(localized: "After removing it, this host can’t be used in Purrdr until you reinstall the host service.")
        guard workingAgents > 0 else { return base }
        let working = String(localized: "Agents working now: \(workingAgents). They keep running, but Purrdr loses its connection to them.")
        return working + "\n" + base
    }
}

/// 一台主機的「移除主機服務」動作。
@MainActor
@Observable
final class HostServiceRemovalModel {
    enum Phase: Equatable {
        case idle
        case removing
        case removed
        case failed(DisplayedError)
    }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private let installer: HostServiceInstaller

    init(installer: HostServiceInstaller) { self.installer = installer }

    func remove() async {
        phase = .removing
        do {
            try await installer.uninstall()
            phase = .removed
        } catch {
            phase = .failed(DisplayedError(error: error))
        }
    }
}

/// 刪除主機的結果(#885)。
public enum HostDeletionOutcome: Equatable, Sendable {
    case removed(hostServiceRemoved: Bool)
    /// 使用者要求一併移除主機服務,但主機連不上或還原失敗:只刪了 app 內設定。
    case hostServiceKept

    public var hostServiceLeftBehind: Bool { self == .hostServiceKept }
}
