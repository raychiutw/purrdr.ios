/// 表單向主機讀清單與選項的兩條規則:晚發出的贏(較早發出、後到的不套用),同一題只有一個進行中的請求。

/// 同一份資料可能同時有幾次讀取:發出時領號,比已套用的舊就不收。
struct ReadOrder {
    private var issued = 0
    private var accepted = 0

    mutating func issue() -> Int {
        issued += 1
        return issued
    }

    /// 這一次(成功或失敗)不比已收下的舊就收下。
    mutating func accept(_ read: Int) -> Bool {
        guard read >= accepted else { return false }
        accepted = read
        return true
    }
}

/// 同一題已經在問就等那一次,不另外問。
@MainActor
final class SharedRequests<Question: Hashable> {
    private var running: [Question: Task<Void, Never>] = [:]

    func run(_ question: Question, _ request: @escaping @MainActor () async -> Void) async {
        if let task = running[question] { return await task.value }
        let task = Task {
            await request()
            running[question] = nil
        }
        running[question] = task
        await task.value
    }
}
