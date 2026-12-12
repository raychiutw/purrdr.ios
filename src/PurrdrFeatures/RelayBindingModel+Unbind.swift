import Foundation
import PurrdrCore

extension RelayBindingModel {
    /// 解綁:有權杖且勾選刪除、而且沒有其他會員綁定時先刪 Worker,再通知後台;成功後刪掉這支手機的權杖。不需要權杖。
    public func unbind() async {
        guard let memberID, !isDeploying, let currentBinding = binding else { return }
        let unbinder = RelayUnbinder(transport: transport, backend: backend)
        do {
            let result = try await unbinder.unbind(
                binding: currentBinding, token: tokens.storedToken(memberID: memberID), deleteWorker: deleteWorkerOnUnbind)
            guard self.memberID == memberID else { return }
            try? tokens.setToken(nil, memberID: memberID)
            clearBindingState()
            phase = .unbound(workerDeleted: result.workerDeleted)
            await onUnbound?()
        } catch is CancellationError {
            return
        } catch {
            guard self.memberID == memberID else { return }
            phase = .problem(RelayBindingProblem(unbindError: error))
        }
    }
}
