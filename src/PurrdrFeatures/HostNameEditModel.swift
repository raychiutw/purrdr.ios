import Foundation
import Observation

/// 主機名稱編輯頁的狀態(#855):返回或按 return 儲存,空白名稱退回原名並說明。
@MainActor
@Observable
final class HostNameEditModel {
    var name: String
    private(set) var problem: String?
    private var savedName: String

    init(name: String) {
        self.name = name
        savedName = name
    }

    /// 儲存目前輸入的名稱;回傳是否可以離開(沒變或已存好)。`rename` 失敗或名稱空白時退回上次存好的名稱。
    @discardableResult
    func commit(rename: (String) throws -> Void) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != savedName else {
            name = trimmed
            problem = nil
            return true
        }
        do {
            guard !trimmed.isEmpty else { throw HostNameProblem.blank }
            try rename(trimmed)
            savedName = trimmed
            name = trimmed
            problem = nil
            return true
        } catch {
            name = savedName
            problem = (error as? HostNameProblem) == .blank ? String(localized: "A host needs a name.") : error.localizedDescription
            return false
        }
    }
}

private enum HostNameProblem: Error, Equatable {
    case blank
}
