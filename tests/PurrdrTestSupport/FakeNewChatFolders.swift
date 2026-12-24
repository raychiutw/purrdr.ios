import Foundation
import PurrdrCore

// 新增對話的資料夾瀏覽替身(#783):資料夾瀏覽是主機服務的 `directory.list`(`HostServiceNewChatFolders`),
// SSH 通道上沒有資料夾腳本了。上層(新增對話、資料夾選擇器)只認 `NewChatFolderBrowsing`,測試用這兩個替身。

/// 不需要預先安排回應的替身:`~` 換成 `/Users/demo`,`~/nope` 之類不存在的資料夾丟 `notFound`,其他路徑原樣。
public struct StubNewChatFolders: NewChatFolderBrowsing {
    public init() {}

    public var canBrowse: Bool { true }

    public func browsingAvailability() async -> NewChatFolderBrowsingAvailability { .available }

    public func list(_ path: String?) async throws -> NewChatFolderListing {
        NewChatFolderListing(path: try await resolve(path ?? "~"), folders: [])
    }

    public func resolve(_ path: String) async throws -> String {
        let path = path.isEmpty ? "~" : path
        if path == "~/nope" || path == "~/gone" { throw NewChatFolderError.notFound(path) }
        if path == "~" { return "/Users/demo" }
        if path.hasPrefix("~/") { return "/Users/demo/" + path.dropFirst(2) }
        return path
    }
}

/// 依序回應預先安排的結果:`expect` 登記「這個路徑(`nil` 或空字串 = 家目錄)回這份清單或這個錯誤」,
/// 收到沒登記的請求丟 `unexpectedRequest`;`unmetExpectations` 列出沒被用到的。
public actor ScriptedNewChatFolders: NewChatFolderBrowsing {
    public struct UnexpectedRequest: Error, Equatable { public var path: String }

    private struct Expectation {
        var path: String
        var result: Result<NewChatFolderListing, any Error>
    }

    private var expectations: [Expectation] = []
    public private(set) var requests: [String] = []

    public init() {}

    public nonisolated var canBrowse: Bool { true }

    public func browsingAvailability() async -> NewChatFolderBrowsingAvailability { .available }

    public func expect(_ path: String, _ listing: NewChatFolderListing) {
        expectations.append(Expectation(path: path, result: .success(listing)))
    }

    public func expect(_ path: String, failure: any Error) {
        expectations.append(Expectation(path: path, result: .failure(failure)))
    }

    public var unmetExpectations: [String] { expectations.map(\.path) }

    public func list(_ path: String?) async throws -> NewChatFolderListing {
        let requested = path ?? ""
        requests.append(requested)
        guard let index = expectations.firstIndex(where: { $0.path == requested }) else {
            throw UnexpectedRequest(path: requested)
        }
        return try expectations.remove(at: index).result.get()
    }

    public func resolve(_ path: String) async throws -> String {
        try await list(path).path
    }
}

/// 讀取停在半路、由測試決定何時回覆的資料夾瀏覽:驗證讀取進行中的畫面狀態。`hold` 之後的請求停住,`release` 放行。
public actor HeldNewChatFolders: NewChatFolderBrowsing {
    private let base: any NewChatFolderBrowsing
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []

    public init(_ base: any NewChatFolderBrowsing) { self.base = base }

    public nonisolated var canBrowse: Bool { true }
    public func browsingAvailability() async -> NewChatFolderBrowsingAvailability { .available }

    public func hold() { isHolding = true }

    /// 之後的請求照常回覆,已經停住的繼續停著(晚到的舊結果)。
    public func letNewRequestsThrough() { isHolding = false }

    /// 等到有請求停住。
    public func waitUntilHeld() async {
        guard held.isEmpty else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    public func release() {
        isHolding = false
        for continuation in held { continuation.resume() }
        held = []
    }

    public func list(_ path: String?) async throws -> NewChatFolderListing {
        if isHolding {
            await withCheckedContinuation { continuation in
                held.append(continuation)
                for arrival in arrivals { arrival.resume() }
                arrivals = []
            }
        }
        return try await base.list(path)
    }

    public func resolve(_ path: String) async throws -> String { try await base.resolve(path) }
}
