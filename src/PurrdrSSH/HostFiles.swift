import Foundation
import PurrdrCore

/// 主機檔案(經 SSH 的一次性腳本):一次往返讀多個檔案;一次往返以 compare-and-swap 寫多個檔案。
///
/// 主機上的操作都改走主機服務(#783);這裡只剩還原舊版 app 加過的公鑰(`AuthorizedKeyInstaller` 經 `ReversibleHostWrite`)
/// 用的讀與寫——協定沒有對應的訊息。不要在這裡加新功能。
public struct HostFiles: Sendable {
    let channel: any HostChannel
    /// 指令期限的計時(測試注入)。
    let sleep: Sleep

    public init(channel: any HostChannel, sleep: @escaping Sleep = Sleeping.task) {
        self.channel = channel
        self.sleep = sleep
    }

    /// 一次往返讀取 `paths`(跟隨 symlink)。每個檔案最多 1 MiB。
    public func read(_ paths: [HostPath]) async throws -> HostFileRead {
        try paths.forEach { try $0.validate() }
        let result = try await run(HostFileScript.read, arguments: paths.map(\.relative))
        guard result.exitCode == 0 else { throw HostFilesError.failed(exitCode: result.exitCode, message: result.stderrText) }
        return try HostFileScript.parseRead(result.stdout, paths: paths)
    }

    /// 一次往返套用 `changes`:先檢查每個檔案都還是預期的版本，全部符合才依序寫入(compare-and-swap)。
    ///
    /// 有一個不符就整批不寫，丟 `HostFilesError.changedSinceRead`。寫入用同資料夾的暫存檔再 `mv`,
    /// 所以讀的人不會看到寫一半的檔案;覆寫既有檔案時保留它的權限。
    public func apply(_ changes: [HostFileChange]) async throws {
        try changes.forEach { try $0.validate() }
        // 指令超過長度上限時依序分批(維持原順序:自己的檔案先、使用者檔案最後),每批各自帶 compare-and-swap 條件。
        for batch in try Self.batches(of: changes) {
            try await applyBatch(batch)
        }
    }

    /// 依序湊成每批指令都不超過上限的分組;單一變更就超過上限丟 `contentTooLarge`。
    static func batches(of changes: [HostFileChange], limit: Int = HostFileScript.maximumCommandLength) throws -> [[HostFileChange]] {
        func fits(_ batch: [HostFileChange]) -> Bool {
            HostFileScript.command(HostFileScript.apply, arguments: batch.flatMap(\.scriptArguments)).utf8.count <= limit
        }
        var result: [[HostFileChange]] = []
        var current: [HostFileChange] = []
        for change in changes {
            if fits(current + [change]) {
                current.append(change)
                continue
            }
            guard !current.isEmpty else { throw HostFilesError.contentTooLarge }
            result.append(current)
            guard fits([change]) else { throw HostFilesError.contentTooLarge }
            current = [change]
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func applyBatch(_ changes: [HostFileChange]) async throws {
        let result = try await run(HostFileScript.apply, arguments: changes.flatMap(\.scriptArguments))
        let detail = String(decoding: result.stdout, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? ""
        switch result.exitCode {
        case 0: return
        case HostFileRequest.ExitCode.changedSinceRead where detail.hasPrefix("changed "): throw HostFilesError.changedSinceRead(HostPath(String(detail.dropFirst("changed ".count))))
        case HostFileRequest.ExitCode.missingDirectory where detail.hasPrefix("nodir "): throw HostFilesError.missingDirectory(HostPath(String(detail.dropFirst("nodir ".count))))
        default: throw HostFilesError.failed(exitCode: result.exitCode, message: result.stderrText)
        }
    }

    private func run(_ script: String, arguments: [String]) async throws -> CommandResult {
        let command = HostFileScript.command(script, arguments: arguments)
        guard command.utf8.count <= HostFileScript.maximumCommandLength else { throw HostFilesError.tooLarge }
        return try await channel.collect(command, deadline: HostCommandDeadline.standard, sleep: sleep)
    }
}
