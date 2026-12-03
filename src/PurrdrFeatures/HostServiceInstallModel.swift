import Foundation
import Observation
import PurrdrCore
import PurrdrHTTPS

/// 加入主機時的「檢查、同意、代裝」(ADR-0018、#778):沒裝主機服務就列出會改什麼，同意一次才安裝;失敗有原因，可還原。
///
/// 同意前只送唯讀的檢查指令,不寫主機。
@MainActor
@Observable
public final class HostServiceInstallModel {
    public enum Phase: Equatable, Sendable {
        case checking
        /// 已有主機服務,不用安裝。
        case alreadyInstalled(version: String?)
        /// 沒裝:畫面列出 `changes` 等使用者同意。
        case needsConsent
        case installing
        case installed(HostServiceInstallation)
        case failed(HostServiceInstallFailure)
        /// 使用者不同意:主機沒有任何改動,這台主機不能加入。
        case declined
        case removing
        case removed
    }

    /// 同意畫面逐項列出的改動。
    public let changes = HostServiceInstallChange.allCases
    public private(set) var phase: Phase = .checking
    /// 同意畫面是更新(主機服務已裝但太舊):重跑同一個安裝就是更新,已配對的裝置保留。
    public private(set) var isUpdate = false
    /// 更新前主機上正在工作的 Agent 數:大於 0 時同意畫面要先告知。
    public private(set) var workingAgents = 0

    /// 沒有注入查詢時的預設:當作沒有 Agent 在工作。
    public static let noWorkingAgents: @Sendable () async -> Int = { 0 }

    @ObservationIgnored private let installer: HostServiceInstaller
    @ObservationIgnored private let minimum: HostServiceVersion
    @ObservationIgnored private let workingAgentCount: @Sendable () async -> Int

    /// - Parameters:
    ///   - minimum: 主機服務要夠新才算可用;預設是 app 要求的最低版本(`HostServiceRequirement.minimumVersion`)。
    ///   - workingAgentCount: 更新前查主機上有幾個 Agent 在工作,同意畫面先告知(不延後更新)。
    public init(
        installer: HostServiceInstaller, minimum: HostServiceVersion = HostServiceRequirement.minimumVersion,
        workingAgentCount: @escaping @Sendable () async -> Int = HostServiceInstallModel.noWorkingAgents
    ) {
        self.installer = installer
        self.minimum = minimum
        self.workingAgentCount = workingAgentCount
    }

    /// 主機服務已可用(本來就有夠新的,或剛裝好):引導可以往下。
    public var isReady: Bool {
        switch phase {
        case .alreadyInstalled, .installed: true
        default: false
        }
    }

    /// 檢查主機有沒有主機服務。沒裝、或比 `minimum` 舊(版本看不懂也算)就到同意畫面,不退回舊的 SSH 腳本(#752)。
    /// 失敗(連不上、逾時)停在 `.failed`,可再呼叫一次重試。
    public func check() async {
        phase = .checking
        isUpdate = false
        workingAgents = 0
        do {
            switch try await installer.check() {
            case .installed(let version):
                let installedVersion = version.flatMap { HostServiceVersion($0) }
                if installedVersion.map({ $0 < minimum }) ?? true {
                    isUpdate = true
                    workingAgents = await workingAgentCount()
                    phase = .needsConsent
                } else {
                    phase = .alreadyInstalled(version: version)
                }
            case .notInstalled: phase = .needsConsent
            }
        } catch {
            phase = .failed(Self.failure(from: error))
        }
    }

    /// 使用者按下「同意並安裝」。只有同意畫面顯示中(`.needsConsent`)才會動作;失敗後重試要先 `check()` 回到同意畫面。
    public func agree() async {
        guard phase == .needsConsent else { return }
        guard let consent = HostServiceInstallConsent(acknowledging: changes) else { return }
        phase = .installing
        do {
            phase = .installed(try await installer.install(consent: consent))
        } catch {
            phase = .failed(Self.failure(from: error))
        }
    }

    /// 使用者不同意:什麼都不寫。
    public func decline() {
        guard phase == .needsConsent else { return }
        phase = .declined
    }

    /// 還原:移除主機服務,主機回到安裝前。
    public func restore() async {
        phase = .removing
        do {
            try await installer.uninstall()
            phase = .removed
        } catch {
            phase = .failed(Self.failure(from: error))
        }
    }

    private static func failure(from error: any Error) -> HostServiceInstallFailure {
        (error as? HostServiceInstallFailure) ?? HostServiceInstallFailure(problem: .other, detail: String(describing: error))
    }
}
