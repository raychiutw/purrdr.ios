import Foundation

/// AVPlayer 能播的影片容器(#773)。
public enum VideoContainer: Sendable, Equatable {
    case mp4, quickTime, m4v

    /// 看檔案開頭的 ftyp 品牌(不看副檔名);不是可播的容器回 `nil`。
    public static func detect(_ header: Data) -> VideoContainer? {
        let bytes = Array(header.prefix(12))
        guard bytes.count == 12, bytes[4..<8].elementsEqual("ftyp".utf8) else { return nil }
        return brands[String(decoding: bytes[8..<12], as: UTF8.self)]
    }

    /// 副檔名是否可能是可播的容器(下載前的粗篩;下載後以 `detect` 為準)。
    public static func isPlayable(fileExtension: String) -> Bool {
        playableExtensions.contains(fileExtension.lowercased())
    }

    private static let playableExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private static let brands: [String: VideoContainer] = [
        "isom": .mp4, "iso2": .mp4, "iso4": .mp4, "iso5": .mp4, "iso6": .mp4, "mp41": .mp4, "mp42": .mp4,
        "avc1": .mp4, "dash": .mp4, "qt  ": .quickTime, "M4V ": .m4v, "M4VH": .m4v, "M4VP": .m4v,
    ]
}

/// 一支影片要怎麼處理:大小與格式的決定(#773)。
public enum VideoPlaybackPlan: Sendable, Equatable {
    case tapToPlay(size: Int?)
    case unsupportedFormat
    case tooLarge(size: Int)

    public static func make(fileExtension: String, size: Int?) -> VideoPlaybackPlan {
        guard VideoContainer.isPlayable(fileExtension: fileExtension) else { return .unsupportedFormat }
        if let size, size > HostFileFetchLimits.maximumSize { return .tooLarge(size: size) }
        return .tapToPlay(size: size)
    }
}

/// 影片讀不到或播不了時,畫面要說明的原因(#773)。
public enum VideoFailure: Sendable, Equatable {
    case tooLarge(size: Int)
    case missing
    case denied
    case unsupportedHost
    case unsupportedFormat
    case failed

    public init?(_ problem: HostFileProblem) {
        switch problem {
        case .tooLarge(let size): self = .tooLarge(size: size)
        case .missing: self = .missing
        case .denied: self = .denied
        case .unsupported: self = .unsupportedHost
        case .notRegularFile, .unreadable, .failed: self = .failed
        case .cancelled: return nil
        }
    }

    /// 點一下可以再試。
    public var canRetry: Bool { self == .failed }
}

/// 影片卡片的播放狀態與事件(#773):純邏輯,AVPlayer 只套用 `VideoPlaybackEffect`。
public struct VideoPlaybackState: Sendable, Equatable {
    public enum PauseReason: Sendable, Equatable { case partlyVisible, background }
    public enum Phase: Sendable, Equatable {
        case idle, loading, playing, paused(PauseReason), failed(VideoFailure)
    }

    /// 可見比例到這個值以上才播放。
    public static let playThreshold = 0.5

    public var phase: Phase = .idle
    public var visibleFraction: Double = 0

    public init() {}
}

public enum VideoPlaybackEvent: Sendable, Equatable {
    case tapPlay
    case downloaded(header: Data)
    case downloadFailed(HostFileProblem)
    case visibility(Double)
    case appBackgrounded
}

public enum VideoPlaybackEffect: Sendable, Equatable {
    case startDownload, cancelDownload, play, pause, releasePlayer
}

public enum VideoPlaybackReducer {
    public static func reduce(_ state: inout VideoPlaybackState, _ event: VideoPlaybackEvent) -> [VideoPlaybackEffect] {
        switch event {
        case .tapPlay: return tapPlay(&state)
        case .downloaded(let header): return downloaded(&state, header: header)
        case .downloadFailed(let problem):
            guard state.phase == .loading else { return [] }
            state.phase = VideoFailure(problem).map { .failed($0) } ?? .idle
            return []
        case .visibility(let fraction): return visibility(&state, fraction: min(max(fraction, 0), 1))
        case .appBackgrounded:
            guard state.phase == .playing else { return [] }
            state.phase = .paused(.background)
            return [.pause]
        }
    }

    private static func tapPlay(_ state: inout VideoPlaybackState) -> [VideoPlaybackEffect] {
        switch state.phase {
        case .idle:
            state.phase = .loading
            return [.startDownload]
        case .failed(let failure) where failure.canRetry:
            state.phase = .loading
            return [.startDownload]
        case .paused:
            state.phase = .playing
            return [.play]
        case .loading, .playing, .failed: return []
        }
    }

    private static func downloaded(_ state: inout VideoPlaybackState, header: Data) -> [VideoPlaybackEffect] {
        guard state.phase == .loading else { return [] }
        guard VideoContainer.detect(header) != nil else {
            state.phase = .failed(.unsupportedFormat)
            return []
        }
        if state.visibleFraction >= VideoPlaybackState.playThreshold {
            state.phase = .playing
            return [.play]
        }
        state.phase = state.visibleFraction > 0 ? .paused(.partlyVisible) : .idle
        return []
    }

    private static func visibility(_ state: inout VideoPlaybackState, fraction: Double) -> [VideoPlaybackEffect] {
        state.visibleFraction = fraction
        let isVisibleEnough = fraction >= VideoPlaybackState.playThreshold
        switch state.phase {
        case .loading where fraction == 0:
            state.phase = .idle
            return [.cancelDownload]
        case .playing where fraction == 0, .paused where fraction == 0:
            state.phase = .idle
            return [.releasePlayer]
        case .playing where !isVisibleEnough:
            state.phase = .paused(.partlyVisible)
            return [.pause]
        case .paused(.partlyVisible) where isVisibleEnough:
            state.phase = .playing
            return [.play]
        default: return []
        }
    }
}

/// 卡片高度在所有狀態都一樣,載入完成換上播放器時列表不跳(#773)。
public enum VideoCardLayout {
    /// 高對寬的比例(16:9)。
    public static let widthToHeight = 9.0 / 16.0

    public static func height(forWidth width: Double, phase: VideoPlaybackState.Phase) -> Double {
        max(width, 0) * widthToHeight
    }
}
