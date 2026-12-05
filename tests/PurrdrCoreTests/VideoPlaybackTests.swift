import Foundation
import PurrdrCore
import Testing

/// 聊天內影片(#773):格式、大小、離開畫面停止、讀不到的說明,都是純邏輯。
@Suite("影片播放的決定")
struct VideoPlaybackTests {
    static func ftyp(_ brand: String) -> Data {
        Data([0, 0, 0, 0x20] + Array("ftyp".utf8) + Array(brand.utf8) + [UInt8](repeating: 0, count: 16))
    }

    // MARK: 格式

    @Test("ftyp 品牌分出 mp4、mov、m4v", arguments: [
        ("isom", VideoContainer.mp4), ("mp42", .mp4), ("qt  ", .quickTime), ("M4V ", .m4v),
    ])
    func detectsPlayableBrands(brand: String, expected: VideoContainer) {
        #expect(VideoContainer.detect(Self.ftyp(brand)) == expected)
    }

    @Test("HEIC 圖片、WebM、空資料、太短的資料都不是可播的影片")
    func rejectsOtherContent() {
        #expect(VideoContainer.detect(Self.ftyp("heic")) == nil)
        #expect(VideoContainer.detect(Data([0x1A, 0x45, 0xDF, 0xA3] + [UInt8](repeating: 0, count: 20))) == nil)
        #expect(VideoContainer.detect(Data()) == nil)
        #expect(VideoContainer.detect(Data(Array("ftyp".utf8))) == nil)
    }

    @Test("副檔名粗篩:大小寫不拘;webm、mkv、avi 不播")
    func extensionScreening() {
        #expect(VideoContainer.isPlayable(fileExtension: "MP4"))
        #expect(VideoContainer.isPlayable(fileExtension: "mov"))
        #expect(VideoContainer.isPlayable(fileExtension: "m4v"))
        #expect(!VideoContainer.isPlayable(fileExtension: "webm"))
        #expect(!VideoContainer.isPlayable(fileExtension: "mkv"))
        #expect(!VideoContainer.isPlayable(fileExtension: ""))
    }

    // MARK: 處理方式(下載到快取再播,不自動載入)

    @Test("可播格式一律等使用者點擊才下載,不自動載入")
    func playableWaitsForTap() {
        #expect(VideoPlaybackPlan.make(fileExtension: "mp4", size: 3_000_000) == .tapToPlay(size: 3_000_000))
        #expect(VideoPlaybackPlan.make(fileExtension: "mp4", size: nil) == .tapToPlay(size: nil))
    }

    @Test("剛好等於上限可以播,超過一個 byte 說太大")
    func sizeBoundary() {
        let limit = HostFileFetchLimits.maximumSize
        #expect(VideoPlaybackPlan.make(fileExtension: "mov", size: limit) == .tapToPlay(size: limit))
        #expect(VideoPlaybackPlan.make(fileExtension: "mov", size: limit + 1) == .tooLarge(size: limit + 1))
    }

    @Test("不支援的格式直接說明,不下載")
    func unsupportedFormatIsExplained() {
        #expect(VideoPlaybackPlan.make(fileExtension: "webm", size: 100) == .unsupportedFormat)
    }

    // MARK: 讀不到的說明

    @Test("取檔問題轉成畫面說明的原因;取消不顯示")
    func problemsBecomeFailures() {
        #expect(VideoFailure(.missing) == .missing)
        #expect(VideoFailure(.denied) == .denied)
        #expect(VideoFailure(.unsupported) == .unsupportedHost)
        #expect(VideoFailure(.tooLarge(size: 9)) == .tooLarge(size: 9))
        #expect(VideoFailure(.unreadable) == .failed)
        #expect(VideoFailure(.notRegularFile) == .failed)
        #expect(VideoFailure(.failed("x")) == .failed)
        #expect(VideoFailure(.cancelled) == nil)
    }

    @Test("只有傳輸失敗類可以再試")
    func retryable() {
        #expect(VideoFailure.failed.canRetry)
        #expect(!VideoFailure.missing.canRetry)
        #expect(!VideoFailure.denied.canRetry)
        #expect(!VideoFailure.unsupportedFormat.canRetry)
        #expect(!VideoFailure.tooLarge(size: 1).canRetry)
        #expect(!VideoFailure.unsupportedHost.canRetry)
    }

    // MARK: 播放狀態

    static func state(_ phase: VideoPlaybackState.Phase, visible: Double = 1) -> VideoPlaybackState {
        var state = VideoPlaybackState()
        state.phase = phase
        state.visibleFraction = visible
        return state
    }

    static func apply(_ state: VideoPlaybackState, _ event: VideoPlaybackEvent) -> (VideoPlaybackState, [VideoPlaybackEffect]) {
        var next = state
        let effects = VideoPlaybackReducer.reduce(&next, event)
        return (next, effects)
    }

    @Test("點播放:開始下載")
    func tapStartsDownload() {
        let (next, effects) = Self.apply(Self.state(.idle), .tapPlay)
        #expect(next.phase == .loading)
        #expect(effects == [.startDownload])
    }

    @Test("下載完且在畫面內:開始播;格式不對:說明,不播")
    func downloadedPlaysOrExplains() {
        let (playing, playEffects) = Self.apply(Self.state(.loading), .downloaded(header: Self.ftyp("isom")))
        #expect(playing.phase == .playing)
        #expect(playEffects == [.play])

        let (failed, failEffects) = Self.apply(Self.state(.loading), .downloaded(header: Data(repeating: 0, count: 32)))
        #expect(failed.phase == .failed(.unsupportedFormat))
        #expect(failEffects.isEmpty)
    }

    @Test("下載完時只露出一半:不播,等捲回來")
    func downloadedWhilePartlyVisible() {
        let (next, effects) = Self.apply(Self.state(.loading, visible: 0.3), .downloaded(header: Self.ftyp("isom")))
        #expect(next.phase == .paused(.partlyVisible))
        #expect(effects.isEmpty)
    }

    @Test("下載失敗:顯示原因;取消回到未載入")
    func downloadFailure() {
        #expect(Self.apply(Self.state(.loading), .downloadFailed(.missing)).0.phase == .failed(.missing))
        #expect(Self.apply(Self.state(.loading), .downloadFailed(.cancelled)).0.phase == .idle)
    }

    @Test("播放中捲到不到一半:暫停;捲回一半以上:接著播")
    func scrollPausesAndResumes() {
        let (paused, pauseEffects) = Self.apply(Self.state(.playing), .visibility(0.4))
        #expect(paused.phase == .paused(.partlyVisible))
        #expect(pauseEffects == [.pause])

        let (resumed, resumeEffects) = Self.apply(paused, .visibility(0.5))
        #expect(resumed.phase == .playing)
        #expect(resumeEffects == [.play])
    }

    @Test("播放中仍有一半以上可見:不動作")
    func stillVisibleKeepsPlaying() {
        let (next, effects) = Self.apply(Self.state(.playing), .visibility(0.7))
        #expect(next.phase == .playing)
        #expect(effects.isEmpty)
    }

    @Test("完全離開畫面:停止並放掉播放器")
    func leavingStopsAndReleases() {
        let (fromPlaying, playingEffects) = Self.apply(Self.state(.playing), .visibility(0))
        #expect(fromPlaying.phase == .idle)
        #expect(playingEffects == [.releasePlayer])

        let (fromPaused, pausedEffects) = Self.apply(Self.state(.paused(.partlyVisible), visible: 0.3), .visibility(0))
        #expect(fromPaused.phase == .idle)
        #expect(pausedEffects == [.releasePlayer])
    }

    @Test("下載中離開畫面:取消下載")
    func leavingCancelsDownload() {
        let (next, effects) = Self.apply(Self.state(.loading), .visibility(0))
        #expect(next.phase == .idle)
        #expect(effects == [.cancelDownload])
    }

    @Test("進背景:暫停,回前景捲動也不自動接著播")
    func backgroundPausesWithoutAutoResume() {
        let (paused, effects) = Self.apply(Self.state(.playing), .appBackgrounded)
        #expect(paused.phase == .paused(.background))
        #expect(effects == [.pause])

        let (stillPaused, resumeEffects) = Self.apply(paused, .visibility(1))
        #expect(stillPaused.phase == .paused(.background))
        #expect(resumeEffects.isEmpty)
    }

    @Test("失敗後點一下再試;不能再試的失敗點了沒反應")
    func retryAfterFailure() {
        let (retry, effects) = Self.apply(Self.state(.failed(.failed)), .tapPlay)
        #expect(retry.phase == .loading)
        #expect(effects == [.startDownload])

        let (denied, deniedEffects) = Self.apply(Self.state(.failed(.denied)), .tapPlay)
        #expect(denied.phase == .failed(.denied))
        #expect(deniedEffects.isEmpty)
    }

    @Test("暫停中點播放:接著播")
    func tapResumesPaused() {
        let (next, effects) = Self.apply(Self.state(.paused(.background)), .tapPlay)
        #expect(next.phase == .playing)
        #expect(effects == [.play])
    }

    @Test("可見比例限制在 0 到 1")
    func fractionIsClamped() {
        #expect(Self.apply(Self.state(.idle), .visibility(7)).0.visibleFraction == 1)
        #expect(Self.apply(Self.state(.idle), .visibility(-3)).0.visibleFraction == 0)
    }

    // MARK: 版面

    @Test("每個狀態的卡片高度都一樣(16:9),換上播放器不跳")
    func heightNeverChangesAcrossPhases() {
        let phases: [VideoPlaybackState.Phase] = [.idle, .loading, .playing, .paused(.background), .failed(.missing)]
        let heights = phases.map { VideoCardLayout.height(forWidth: 320, phase: $0) }
        #expect(heights.allSatisfy { $0 == 180 })
        #expect(VideoCardLayout.height(forWidth: 0, phase: .idle) == 0)
        #expect(VideoCardLayout.height(forWidth: -5, phase: .idle) == 0)
    }
}
