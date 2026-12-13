import Foundation
import PurrdrCore

/// 移除這支手機上的中繼服務,與明確刪除 Cloudflare 上的 Worker(purrdr.ios#1329)。
extension RelayBindingModel {
    /// 只刪這支手機的權杖與清單項目;Cloudflare 上的 Worker、別支手機與主機都不受影響。
    public func remove(accountID: String) async {
        guard !isDeploying else { return }
        try? tokens.setToken(nil, accountID: accountID)
        serviceStore.remove(accountID: accountID)
        load()
        phase = .removed(accountID: accountID)
        await onServicesChanged?()
    }

    /// 使用者要求刪除 Worker:先記下這支手機上用它的主機,等 `confirmWorkerDeletion()` 才呼叫 Cloudflare。需要該帳號的權杖。
    public func requestWorkerDeletion(accountID: String) {
        guard !isDeploying, let service = services.first(where: { $0.accountID == accountID }) else { return }
        guard tokens.storedToken(accountID: accountID) != nil else {
            phase = .problem(.tokenMissing)
            return
        }
        workerDeletionPrompt = WorkerDeletionPrompt(accountID: accountID, relayURL: service.relayURL, hostNames: hostNamesUsingRelay(service.relayURL))
    }

    public func cancelWorkerDeletion() { workerDeletionPrompt = nil }

    /// 刪除 Cloudflare 上的 Worker;成功後這個中繼服務也從這支手機移除,失敗時清單與權杖都留著。
    public func confirmWorkerDeletion() async {
        guard let prompt = workerDeletionPrompt, !isDeploying else { return }
        workerDeletionPrompt = nil
        guard let token = tokens.storedToken(accountID: prompt.accountID) else {
            phase = .problem(.tokenMissing)
            return
        }
        do {
            try await RelayWorkerRemover(transport: transport).deleteWorker(accountID: prompt.accountID, token: token)
        } catch is CancellationError {
            return
        } catch {
            phase = .problem(RelayBindingProblem(deleteError: error))
            return
        }
        try? tokens.setToken(nil, accountID: prompt.accountID)
        serviceStore.remove(accountID: prompt.accountID)
        load()
        phase = .workerDeleted(accountID: prompt.accountID)
        await onServicesChanged?()
    }
}
