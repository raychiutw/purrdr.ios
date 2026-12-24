import Foundation
import Observation

/// 原地換資料夾的讀取(新增聊天的資料夾瀏覽、移動與複製的目的地共用):讀取中不動現有內容,結果到了才由 `apply` 換上;
/// 又開始新的讀取時,舊的結果丟棄。讀取中 ✓ 停用(`isLoading`):按得到時,選的一定是畫面上的那個資料夾。
@MainActor
@Observable
final class FolderReading {
    private(set) var isLoading = false
    @ObservationIgnored private var generation = 0

    func read<Value: Sendable>(
        _ operation: @escaping @MainActor () async throws -> Value, apply: @escaping @MainActor (Result<Value, any Error>) -> Void
    ) async {
        generation += 1
        let generation = generation
        isLoading = true
        // 自己的 Task:畫面的 `.task` 被取消時讀取照常完成,不把取消當成讀取失敗。
        await Task {
            let result: Result<Value, any Error>
            do { result = .success(try await operation()) } catch { result = .failure(error) }
            guard self.generation == generation else { return }
            isLoading = false
            apply(result)
        }.value
    }
}
