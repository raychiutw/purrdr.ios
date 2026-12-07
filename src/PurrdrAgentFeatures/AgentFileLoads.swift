import Foundation
import Observation
import PurrdrCore
import Synchronization

/// 聊天裡圖片卡片的載入狀態(#225)與點開檔案的下載(#228),每台主機一份(快取跨聊天共用)。畫面在卡片出現時呼叫 `load`,離開畫面時取消。
@MainActor
@Observable
public final class AgentFileLoads {
    public enum State: Equatable {
        case loading
        case loaded(Data, version: HostFileVersion)
        /// 超過自動載入上限，等使用者點擊。
        case overAutomaticLimit(size: Int)
        /// 超過取檔上限，不能載入。
        case tooLarge(size: Int)
        case missing
        /// 存取規則不允許(工作目錄之外且對話紀錄沒出現過、排除清單、symlink 跳出)。
        case denied
        /// 這台主機還不能取檔(Windows、HTTPS 主機)。
        case unsupported
        /// 不是一般檔案、讀不到或傳輸失敗;可以再試。
        case failed
    }

    /// 主機路徑 → 狀態。
    public private(set) var states: [String: State] = [:]
    private let loader: HostFileLoader

    /// 縮圖與尺寸的記憶體快取(#482):圖片卡片、使用者泡泡與檔案縮圖共用,捲出再捲回與再次顯示不重新解碼。
    public let thumbnails = HostImageCache<ThumbnailImage>(cost: { $0.cost })

    /// 點開的非圖片檔案(#228):主機路徑 → 狀態。
    public private(set) var opens: [String: OpenState] = [:]
    private let downloader: HostFileDownloader
    private var openTasks: [String: Task<HostFileDownloader.Outcome, Never>] = [:]
    private var thumbnailTasks: [String: ThumbnailDownload] = [:]

    /// - Parameter downloadDirectory: 點開的檔案下載到這裡(app 傳這台主機在 Caches 底下的資料夾)。
    public init(fetcher: any HostFileFetching, downloadDirectory: URL = AgentFileLoads.defaultDownloadDirectory) {
        loader = HostFileLoader(fetcher: fetcher)
        downloader = HostFileDownloader(fetcher: fetcher, directory: downloadDirectory)
    }

    /// 點開的檔案的狀態(#228)。
    public enum OpenState: Equatable {
        case downloading(received: Int, total: Int)
        /// 已下載到快取，給 QuickLook 與分享。
        case ready(URL)
        /// 超過點擊開啟的上限(25 MiB)。
        case tooLarge(size: Int)
        case missing
        case denied
        case unsupported
        /// 不是一般檔案、讀不到或傳輸失敗;可以再試。
        case failed
    }

    /// 沒指定時的下載資料夾:系統可清除的 Caches 底下。
    public nonisolated static var defaultDownloadDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appending(path: "HostFiles", directoryHint: .isDirectory)
    }

    /// 點開檔案：下載到快取(版本沒變只查狀態)。回傳可交給 QuickLook 的檔案;取消、超過上限或失敗時 `nil`,原因在 `opens`。
    @discardableResult
    public func open(_ path: String, scope: HostFileAccessScope) async -> URL? {
        openTasks[path]?.cancel()
        opens[path] = .downloading(received: 0, total: 0)
        let downloader = downloader
        let thumbnail = thumbnailTasks[path]?.task
        let task = Task { [weak self] in
            _ = await thumbnail?.value
            return await downloader.download(path, scope: scope) { received, total in
                Task { @MainActor in self?.reportProgress(path, received: received, total: total) }
            }
        }
        openTasks[path] = task
        let result = await task.value
        // 這次的下載已被新的點擊取代時，不覆寫新的狀態。
        guard openTasks[path] == task else { return nil }
        openTasks[path] = nil
        switch result {
        case .downloaded(let file, _):
            opens[path] = .ready(file)
            return file
        case .unavailable(let problem):
            opens[path] = Shown(problem).map(OpenState.init)
            return nil
        }
    }

    /// 縮圖用的下載(#937):下載到快取、回檔案 URL,但不寫 `opens`、不取消也不被使用者點開的下載取代;失敗無聲回 `nil`。
    /// 同一個路徑同時只下載一份(避免兩份寫同一個快取檔):
    /// - 已有進行中的點開下載:等它的結果,不另開一份;
    /// - 已有進行中的縮圖下載:共用它;
    /// - 使用者之後點開:`open` 先等縮圖那份完成(之後只查狀態)。
    /// 呼叫端被取消(列消失)時,自己開的那份下載一併取消;共用別人那份的不取消它。
    public func fetchForThumbnail(_ path: String, scope: HostFileAccessScope) async -> URL? {
        if let opening = openTasks[path] {
            guard case .downloaded(let file, _) = await opening.value else { return nil }
            return file
        }
        let download: ThumbnailDownload
        if let running = thumbnailTasks[path] {
            download = running
        } else {
            let downloader = downloader
            let task = Task { () -> URL? in
                guard case .downloaded(let file, _) = await downloader.download(path, scope: scope, progress: { _, _ in }) else { return nil }
                return file
            }
            download = ThumbnailDownload(task: task)
            thumbnailTasks[path] = download
        }
        // 引用計數(#1065):下載是共用的,只有最後一個等待者也離開(被取消)才取消它,先走的不連累還在等的。
        let waiter = download.join()
        let file = await withTaskCancellationHandler { await download.task.value } onCancel: { waiter.leave() }
        waiter.leave()
        // 等待期間同一路徑可能已登記新的下載,只清掉自己這份。
        if thumbnailTasks[path] === download { thumbnailTasks[path] = nil }
        return file
    }

    /// 一份共用的縮圖下載與它的等待者計數(#1065)。
    private final class ThumbnailDownload: Sendable {
        let task: Task<URL?, Never>
        private let waiters = Mutex<Int>(0)

        init(task: Task<URL?, Never>) { self.task = task }

        /// 多一個等待者;回傳的 `Waiter` 離開一次只算一次。
        func join() -> Waiter {
            waiters.withLock { $0 += 1 }
            return Waiter(download: self)
        }

        fileprivate func leaveOnce() {
            let remaining = waiters.withLock { count -> Int in
                count -= 1
                return count
            }
            if remaining <= 0 { task.cancel() }
        }

        final class Waiter: Sendable {
            private let download: ThumbnailDownload
            private let left = Mutex<Bool>(false)

            fileprivate init(download: ThumbnailDownload) { self.download = download }

            /// 取消或正常結束都會呼叫;只有第一次有效。
            func leave() {
                let first = left.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                if first { download.leaveOnce() }
            }
        }
    }

    /// 取消下載，狀態回到未開啟。
    public func cancelOpen(_ path: String) {
        openTasks[path]?.cancel()
        if case .downloading = opens[path] { opens[path] = nil }
    }

    private func reportProgress(_ path: String, received: Int, total: Int) {
        guard case .downloading = opens[path] else { return }
        opens[path] = .downloading(received: received, total: total)
    }

    /// 載入一張圖。已載入的照樣先查狀態(版本沒變用快取、不傳內容)。
    /// - Parameters:
    ///   - userRequested: 使用者點了「載入」:上限放寬到 25 MiB,也不限圖片格式。
    ///   - decodesWithImageIO: 內容會交給 ImageIO 解碼(Agent 寫出的圖片):不是 PNG／JPEG／HEIC／GIF／WebP 的要點擊才載入(#579)。
    public func load(_ path: String, scope: HostFileAccessScope, userRequested: Bool = false, decodesWithImageIO: Bool = false) async {
        // 已顯示縮圖時不換回載入中，版本變了才換圖。
        let isShowing = if case .loaded = states[path] { true } else { false }
        if !isShowing || userRequested { states[path] = .loading }
        let result = await loader.load(path, scope: scope, userRequested: userRequested, automaticImageFormatsOnly: decodesWithImageIO)
        switch result {
        case .loaded(let data, let version): states[path] = .loaded(data, version: version)
        case .overAutomaticLimit(let size): states[path] = .overAutomaticLimit(size: size)
        case .unavailable(let problem):
            if let shown = Shown(problem) {
                states[path] = State(shown)
            } else if states[path] == .loading {
                states[path] = nil
            }
        }
    }

    /// 只查狀態的檔案資訊(#429):使用者送出的非圖片檔案卡片顯示大小或原因，不下載內容。
    public enum Info: Equatable {
        case available(size: Int)
        case tooLarge(size: Int)
        case missing
        case denied
        case unsupported
        case failed
    }

    /// 主機路徑 → 檔案資訊。
    public private(set) var infos: [String: Info] = [:]

    /// 查檔案大小與是否還在(只查狀態;取消時維持原狀)。
    public func inspect(_ path: String, scope: HostFileAccessScope) async {
        switch await loader.size(of: path, scope: scope) {
        case .success(let size): infos[path] = size > HostFileFetchLimits.maximumSize ? .tooLarge(size: size) : .available(size: size)
        case .failure(let problem):
            guard let shown = Shown(problem) else { return }
            infos[path] = switch shown {
            case .tooLarge(let size): .tooLarge(size: size)
            case .missing: .missing
            case .denied: .denied
            case .unsupported: .unsupported
            case .failed: .failed
            }
        }
    }

    /// 載入與點開共用：拿不到檔案時畫面顯示的原因;取消回 `nil`(回到未載入)。
    enum Shown {
        case tooLarge(size: Int)
        case missing
        case denied
        case unsupported
        /// 不是一般檔案、讀不到或傳輸失敗;可以再試。
        case failed

        init?(_ problem: HostFileProblem) {
            switch problem {
            case .tooLarge(let size): self = .tooLarge(size: size)
            case .missing: self = .missing
            case .denied: self = .denied
            case .unsupported: self = .unsupported
            case .notRegularFile, .unreadable, .failed: self = .failed
            case .cancelled: return nil
            }
        }
    }
}

extension AgentFileLoads.State {
    init(_ shown: AgentFileLoads.Shown) {
        switch shown {
        case .tooLarge(let size): self = .tooLarge(size: size)
        case .missing: self = .missing
        case .denied: self = .denied
        case .unsupported: self = .unsupported
        case .failed: self = .failed
        }
    }
}

extension AgentFileLoads.OpenState {
    init(_ shown: AgentFileLoads.Shown) {
        switch shown {
        case .tooLarge(let size): self = .tooLarge(size: size)
        case .missing: self = .missing
        case .denied: self = .denied
        case .unsupported: self = .unsupported
        case .failed: self = .failed
        }
    }
}
