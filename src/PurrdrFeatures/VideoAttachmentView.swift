import AVFoundation
import AVKit
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 失敗原因的畫面文字(#773);決定在 `VideoFailure`。
struct VideoFailureDisplay {
    let failure: VideoFailure

    var message: String {
        switch failure {
        case .tooLarge(let size):
            String(localized: "Video is too large to play here (\(Int64(size).formatted(.byteCount(style: .file)))). Open it on the host.")
        case .missing: String(localized: "This video is no longer on the host.")
        case .denied: String(localized: "Purrdr doesn’t open files in this location.")
        case .unsupportedHost: String(localized: "Video playback isn’t available for this host yet.")
        case .unsupportedFormat: String(localized: "This video format can’t be played here.")
        case .failed: String(localized: "Couldn’t load the video.")
        }
    }
}

/// 聊天裡的影片卡片(#773):點一下下載到快取再用 AVPlayer 播;決定都在 `VideoPlaybackReducer`,這裡只套用結果。
/// 卡片高度固定 16:9(`VideoCardLayout`),換上播放器不改變列高。
struct VideoAttachmentView: View {
    let card: AgentFileCard
    @Environment(\.agentImages) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = VideoPlaybackState()
    @State private var player: AVPlayer?
    @State private var fileURL: URL?
    @State private var downloadTask: Task<Void, Never>?
    @State private var isHalfVisible = false
    @State private var isAnyVisible = false

    private var plan: VideoPlaybackPlan {
        VideoPlaybackPlan.make(fileExtension: card.file.fileExtension, size: card.file.byteCount)
    }

    var body: some View {
        ZStack {
            Color.clear
            content
        }
        .aspectRatio(1 / VideoCardLayout.widthToHeight, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .card(cornerRadius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Video: \(card.file.name)"))
        .accessibilityIdentifier("conversation.video")
        .onAppear { applyPlanRefusal(); send(.visibility(1)) }
        .onDisappear { send(.visibility(0)) }
        .onScrollVisibilityChange(threshold: 0.5) { isHalfVisible = $0; reportVisibility() }
        .onScrollVisibilityChange(threshold: 0.01) { isAnyVisible = $0; reportVisibility() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { send(.appBackgrounded) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .idle:
            Button { send(.tapPlay) } label: {
                VStack(spacing: 6) {
                    Image(systemName: "play.circle.fill").font(.largeTitle)
                    Text(verbatim: card.file.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if let size = card.file.byteCount {
                        Text(verbatim: Int64(size).formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(.palette(.inkSecondary))
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Play video"))
            .accessibilityIdentifier("conversation.video.play")
        case .loading:
            SkeletonBlock(height: nil, cornerRadius: 0).skeleton(identifier: "conversation.video.loading", label: "Loading video…")
        case .playing, .paused:
            if let player {
                VideoPlayer(player: player)
            }
        case .failed(let failure):
            VStack(spacing: 8) {
                Text(verbatim: VideoFailureDisplay(failure: failure).message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                if failure.canRetry {
                    Button("Try Again") { send(.tapPlay) }
                        .frame(minHeight: 44)
                }
            }
            .padding(12)
            .accessibilityIdentifier("conversation.video.failure")
        }
    }

    /// 兩個門檻合成可見比例:一半以上 1、露出一點 0.25、完全離開 0。
    private func reportVisibility() {
        send(.visibility(isHalfVisible ? 1 : isAnyVisible ? 0.25 : 0))
    }

    /// 格式或大小不能播:一出現就說明,不等使用者點。
    private func applyPlanRefusal() {
        guard state.phase == .idle else { return }
        switch plan {
        case .unsupportedFormat: state.phase = .failed(.unsupportedFormat)
        case .tooLarge(let size): state.phase = .failed(.tooLarge(size: size))
        case .tapToPlay: break
        }
    }

    private func send(_ event: VideoPlaybackEvent) {
        let effects = VideoPlaybackReducer.reduce(&state, event)
        for effect in effects { apply(effect) }
    }

    private func apply(_ effect: VideoPlaybackEffect) {
        switch effect {
        case .startDownload: startDownload()
        case .cancelDownload:
            downloadTask?.cancel()
            context.loads?.cancelOpen(card.file.path)
        case .play:
            if player == nil, let fileURL { player = AVPlayer(url: fileURL) }
            player?.play()
        case .pause: player?.pause()
        case .releasePlayer:
            player?.pause()
            player = nil
        }
    }

    private func startDownload() {
        guard let loads = context.loads else { send(.downloadFailed(.unsupported)); return }
        let path = card.file.path
        let scope = context.scope()
        downloadTask?.cancel()
        downloadTask = Task {
            guard let file = await loads.open(path, scope: scope) else {
                send(.downloadFailed(Self.problem(from: loads.opens[path])))
                return
            }
            guard !Task.isCancelled else { return }
            let header = Self.header(of: file)
            fileURL = file
            if VideoContainer.detect(header) != nil { player = AVPlayer(url: file) }
            send(.downloaded(header: header))
        }
    }

    /// 檔案開頭 12 bytes,下載後確認容器格式。
    private static func header(of file: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 12)) ?? Data()
    }

    /// `open` 失敗時狀態裡留著原因;沒有(被取消)就是取消。
    private static func problem(from state: AgentFileLoads.OpenState?) -> HostFileProblem {
        switch state {
        case .tooLarge(let size): .tooLarge(size: size)
        case .missing: .missing
        case .denied: .denied
        case .unsupported: .unsupported
        case .failed: .failed("video download failed")
        case .downloading, .ready, nil: .cancelled
        }
    }
}
