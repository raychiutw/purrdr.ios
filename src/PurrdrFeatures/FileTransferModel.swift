import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機檔案管理的上傳與下載(#1138、spec #1131 故事 8~10、24、25):從檔案頁挑一個檔案上傳到目前的資料夾、把主機上的檔案下載到快取並分享。
///
/// 大小規則在核心的 `HostFileTransferPolicy`(直連 200 MiB;中繼超過 10 MiB 先確認、超過 50 MiB 不給傳),這裡只負責流程:
/// 判斷 → (需要時等使用者確認)→ 傳輸 → 進度與取消。同一時間只做一件事。
/// 上傳沿用 `folder.upload.*`(同名自動改名、永不覆寫);下載是 `files.download` 分塊寫進快取(`HostFileManagementDownloader`,取消或失敗不留暫存檔)。
/// 檔案頁建立傳輸 model 要的設定(連線方式決定走直連還是中繼規則、下載器)。
public struct FileTransferSetup: Sendable {
    public var downloader: HostFileManagementDownloader?
    public var route: HostFileTransferPolicy.Route

    public init(downloader: HostFileManagementDownloader? = nil, route: HostFileTransferPolicy.Route = .direct) {
        self.downloader = downloader
        self.route = route
    }
}

@MainActor
@Observable
public final class FileTransferModel {
    public enum Direction: Sendable, Equatable {
        case upload
        case download
    }

    /// 進行中的傳輸。`total` 為 0 表示還不知道大小(顯示不定長度的轉圈)。
    public struct Active: Equatable, Sendable {
        public var name: String
        public var direction: Direction
        public var done: Int
        public var total: Int

        public var fraction: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }
    }

    /// 經中繼傳大檔前要使用者確認(會用掉中繼額度)。
    public struct Confirmation: Equatable, Sendable {
        public var name: String
        public var size: Int
        public var direction: Direction
    }

    public private(set) var active: Active?
    public private(set) var confirmation: Confirmation?
    /// 下載好、等著分享的檔案(畫面綁分享 sheet;使用者關掉時設回 `nil`)。
    public var shareFile: URL?

    private let folders: HostFolders
    private let downloader: HostFileManagementDownloader?
    private let route: HostFileTransferPolicy.Route
    private let hostMaximum: @MainActor () -> Int?
    private let reportError: @MainActor (DisplayedError) -> Void
    private let reportRenamed: @MainActor (String) -> Void
    private let didUpload: @MainActor () async -> Void
    private let addFolderCommand: @MainActor () async -> String?
    private var pending: Pending?
    private var task: Task<Void, Never>?

    /// - Parameters:
    ///   - downloader: 下載到快取(上限要放寬到 `HostFileTransferPolicy.absoluteMaximum`,大小由這裡先判斷);`nil` 時不能下載。
    ///   - hostMaximum: 主機回報的單檔上限(讀得到才有)。
    ///   - reportError: 失敗與拒絕的說明(檔案頁的提示列)。
    ///   - reportRenamed: 同名自動改名後的檔名。
    ///   - didUpload: 上傳完成後(檔案頁重新整理清單)。
    ///   - addFolderCommand: 主機拒絕這個資料夾(不在允許的資料夾內)時,要顯示的「加入資料夾」指令範例(`files.roots` 的 `add_command_example`);拿不到就只說明不能存。
    public init(
        folders: HostFolders, downloader: HostFileManagementDownloader?, route: HostFileTransferPolicy.Route,
        hostMaximum: @escaping @MainActor () -> Int? = { nil },
        reportError: @escaping @MainActor (DisplayedError) -> Void, reportRenamed: @escaping @MainActor (String) -> Void,
        didUpload: @escaping @MainActor () async -> Void,
        addFolderCommand: @escaping @MainActor () async -> String? = { nil }
    ) {
        self.addFolderCommand = addFolderCommand
        self.folders = folders
        self.downloader = downloader
        self.route = route
        self.hostMaximum = hostMaximum
        self.reportError = reportError
        self.reportRenamed = reportRenamed
        self.didUpload = didUpload
    }

    /// 正在上傳的檔名(頂列「＋」換成轉圈用)。
    public var uploadingName: String? {
        guard let active, active.direction == .upload else { return nil }
        return active.name
    }

    public var isBusy: Bool { active != nil || confirmation != nil }

    /// 可以下載:有下載能力。
    public var canDownload: Bool { downloader != nil }

    // MARK: - 上傳

    /// 上傳文件挑選器選到的檔案到 `folder`。先看大小:超過上限不讀檔、不送;經中繼超過 10 MiB 等使用者確認。
    public func startUpload(fileAt url: URL, to folder: String) {
        guard !isBusy else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            reportError(DisplayedError(String(localized: "Couldn’t read this file."), category: "FileTransfer", code: "fileUnreadable"))
            return
        }
        let name = url.lastPathComponent
        let pending = Pending.upload(url: url, folder: folder, scoped: scoped)
        switch HostFileTransferPolicy.evaluate(size: size, route: route, hostMaximum: hostMaximum()) {
        case .allowed:
            run(pending, name: name, size: size)
        case .confirmRelayQuota:
            self.pending = pending
            confirmation = Confirmation(name: name, size: size, direction: .upload)
        case let refused:
            release(pending)
            reportError(Self.refusal(refused))
        }
    }

    // MARK: - 下載與分享

    /// 把主機上的檔案下載到快取,完成後設定 `shareFile`(畫面開分享 sheet)。`size` 是列表上已知的大小。
    public func startDownload(path: String, name: String, size: Int) {
        guard downloader != nil, !isBusy else { return }
        switch HostFileTransferPolicy.evaluate(size: size, route: route, hostMaximum: hostMaximum()) {
        case .allowed:
            run(.download(path: path, name: name), name: name, size: size)
        case .confirmRelayQuota:
            pending = .download(path: path, name: name)
            confirmation = Confirmation(name: name, size: size, direction: .download)
        case let refused:
            reportError(Self.refusal(refused))
        }
    }

    // MARK: - 確認與取消

    /// 使用者同意用掉中繼額度:開始傳輸。
    public func confirmRelayQuota() {
        guard let pending, let confirmation else { return }
        self.pending = nil
        self.confirmation = nil
        run(pending, name: confirmation.name, size: confirmation.size)
    }

    /// 使用者不同意:什麼都不傳。
    public func declineRelayQuota() {
        if let pending { release(pending) }
        pending = nil
        confirmation = nil
    }

    /// 等進行中的傳輸結束(測試用)。
    public func finished() async { await task?.value }

    /// 取消進行中的傳輸(不留殘檔:下載的暫存檔由下載器刪除;上傳在主機收滿前不會出現檔案)。
    public func cancel() { task?.cancel() }

    // MARK: - 傳輸

    private func run(_ pending: Pending, name: String, size: Int) {
        active = Active(name: name, direction: pending.direction, done: 0, total: size)
        task = Task {
            await perform(pending, name: name)
            active = nil
            task = nil
        }
    }

    private func perform(_ pending: Pending, name: String) async {
        defer { release(pending) }
        do {
            switch pending {
            case .upload(let url, let folder, _):
                let data = try await Self.read(url)
                let outcome = try await folders.upload(data, named: name, to: folder) { [weak self] sent, total in
                    Task { @MainActor in self?.update(done: sent, total: total) }
                }
                if outcome.renamed { reportRenamed(HostPathSyntax.lastComponent(outcome.path).map(String.init) ?? outcome.path) }
                await didUpload()
            case .download(let path, _):
                guard let downloader else { return }
                let file = try await downloader.download(path) { [weak self] received, total in
                    Task { @MainActor in self?.update(done: received, total: total) }
                }
                shareFile = file
            }
        } catch is CancellationError {
            // 使用者取消:不提示。
        } catch HostFolderError.notAllowed {
            // 上傳限制在允許的資料夾內(預設家目錄):白話說明加上一行可拷貝的指令。
            let error = HostFolderError.notAllowed
            if let command = await addFolderCommand() {
                reportError(DisplayedError(Self.notAllowedText(command: command), error: error))
            } else {
                reportError(DisplayedError(Self.message(for: error), error: error))
            }
        } catch {
            reportError(DisplayedError(Self.message(for: error), error: error))
        }
    }

    /// 資料夾不在允許範圍內:一步一句的動作,指令範例原樣附上。
    static func notAllowedText(command: String) -> String {
        String(localized: "Purrdr can’t save files in this folder yet. To allow it, open a terminal on the host and paste this command. Put your folder where the example folder is: \(command)")
    }

    private func update(done: Int, total: Int) {
        guard active != nil else { return }
        active?.done = done
        active?.total = total
    }

    private func release(_ pending: Pending) {
        if case .upload(let url, _, let scoped) = pending, scoped { url.stopAccessingSecurityScopedResource() }
    }

    /// 讀檔放在主執行緒之外(映射,不一次載入)。
    private nonisolated static func read(_ url: URL) async throws -> Data {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw HostFolderError.cannotOpen(url.lastPathComponent)
        }
        return data
    }

    // MARK: - 說明文字

    /// 超過上限的拒絕說明。
    static func refusal(_ verdict: HostFileTransferPolicy.Verdict) -> DisplayedError {
        switch verdict {
        case .tooLargeForDirect:
            DisplayedError(
                String(localized: "Purrdr can’t transfer files over 200 MiB."), category: "FileTransfer", code: "tooLargeForDirect")
        case .tooLargeForRelay:
            DisplayedError(
                String(localized: "Files over 50 MiB can’t go through the relay. Connect to this host directly to transfer larger files."),
                category: "FileTransfer", code: "tooLargeForRelay")
        case .exceedsHostLimit(let limit):
            DisplayedError(
                String(localized: "This host only accepts files up to \(limit.formatted(.byteCount(style: .binary)))."),
                category: "FileTransfer", code: "exceedsHostLimit")
        case .allowed, .confirmRelayQuota:
            DisplayedError(String(localized: "Couldn’t transfer this file."), category: "FileTransfer", code: "unexpected")
        }
    }

    static func message(for error: any Error) -> String {
        switch error {
        case HostFolderError.tooLarge:
            String(localized: "This file is too large to send.")
        case HostFileManagementError.tooLarge:
            String(localized: "This file is too large to download.")
        case HostFolderError.cannotOpen:
            String(localized: "Couldn’t read this file.")
        default:
            FolderBrowserModel.message(for: error)
        }
    }
}

fileprivate enum Pending {
    case upload(url: URL, folder: String, scoped: Bool)
    case download(path: String, name: String)

    var direction: FileTransferModel.Direction {
        switch self {
        case .upload: .upload
        case .download: .download
        }
    }
}
