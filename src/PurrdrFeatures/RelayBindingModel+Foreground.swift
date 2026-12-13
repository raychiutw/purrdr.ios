import Foundation
import PurrdrCore

extension RelayBindingModel {
    /// 回前景檢查更新的最短間隔。
    public static let foregroundRefreshInterval: TimeInterval = 60

    /// 回前景時重讀本機清單;有權杖且內建版較新的中繼服務自動更新(一分鐘最多一次)。
    /// 更新判斷是內建版本對 Worker 的 `/version`,只往新版更新,不問後台。
    public func refreshOnForeground() async {
        load()
        if let lastForegroundCheck, now().timeIntervalSince(lastForegroundCheck) < Self.foregroundRefreshInterval { return }
        lastForegroundCheck = now()
        await updateOutdatedServices()
    }

    /// 沒有進行中或待使用者回答的操作、也沒有半途輸入的權杖時,逐一更新有權杖且內建版比已記的新的中繼服務;失敗的不擋其他帳號。
    private func updateOutdatedServices() async {
        guard trimmedInput.isEmpty, let artifact else { return }
        let mayRun: Bool = switch phase {
        case .idle, .done, .removed, .workerDeleted: true
        case .problem(let problem): problem.canRetry
        case .deploying, .chooseAccount: false
        }
        guard mayRun else { return }
        let outdated = services.filter {
            hasToken(accountID: $0.accountID) && RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: artifact.version, deployedVersion: $0.version)
        }
        var firstProblem: Phase?
        var lastResult: Phase?
        for service in outdated {
            guard let token = tokens.storedToken(accountID: service.accountID) else { continue }
            let result = await deployOnce(token: token, accountID: service.accountID, isAutomatic: true)
            if case .problem = result { firstProblem = firstProblem ?? result } else { lastResult = result }
        }
        if let outcome = firstProblem ?? lastResult { phase = outcome }
    }
}
