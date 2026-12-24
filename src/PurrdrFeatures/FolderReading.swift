import Foundation
import Observation

/// 原地換資料夾的讀取(新增聊天的資料夾瀏覽、移動與複製的目的地共用):讀取中不動現有內容,結果到了才由 `apply` 換上;
/// 又開始新的讀取時,舊的結果丟棄。
@MainActor
@Observable
final class FolderReading {
    private(set) var isLoading = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var current: Task<Void, Never>?

    func read<Value: Sendable>(
        _ operation: @escaping @MainActor () async throws -> Value, apply: @escaping @MainActor (Result<Value, any Error>) -> Void
    ) async {
        generation += 1
        let generation = generation
        isLoading = true
        let task = Task {
            let result: Result<Value, any Error>
            do { result = .success(try await operation()) } catch { result = .failure(error) }
            guard self.generation == generation else { return }
            isLoading = false
            apply(result)
        }
        current = task
        await task.value
    }

    /// 等到沒有進行中的讀取:剛點進一個資料夾就按 ✓ 時,選的是點進去的那個,不是還留在畫面上的上一個。
    func settle() async {
        while isLoading, let current { await current.value }
    }
}
