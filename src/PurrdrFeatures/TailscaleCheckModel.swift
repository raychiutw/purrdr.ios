import Foundation
import Observation
import PurrdrCore

/// 畫面上的一筆:某一台主機要求重新登入 Tailscale。
public struct TailscaleCheckRequest: Identifiable, Equatable, Sendable {
    public let endpoint: SSHEndpoint?
    public let url: URL?
    public var id: SSHEndpoint? { endpoint }

    public init(endpoint: SSHEndpoint?, url: URL?) {
        self.endpoint = endpoint
        self.url = url
    }
}

/// Tailscale SSH check mode 的提示：主機要求重新驗證時寫出是哪一台、顯示驗證網址(使用者按下才開)與「取消」。
///
/// 主機通道經 `observer` 回報(在 event loop 上);這裡依回報順序轉到 main actor。驗證完成後通道自己繼續，
/// 等待中的指令自動接著跑，那一筆隨之收起。所有主機通道共用一個;同時可有多台在等,彼此不影響,
/// 同一台主機的多條連線(例如測試連線與列表)併成一筆。
@MainActor
@Observable
public final class TailscaleCheckModel {
    /// 等待中的撥號,依回報順序。
    private var prompts: [TailscaleCheckPrompt] = []

    /// 畫面上的提示,每台主機一筆,依第一次要求的順序;網址取最新的。
    public var requests: [TailscaleCheckRequest] {
        prompts.reduce(into: []) { requests, prompt in
            let request = TailscaleCheckRequest(endpoint: prompt.endpoint, url: prompt.url)
            if let index = requests.firstIndex(where: { $0.endpoint == prompt.endpoint }) {
                requests[index] = request
            } else {
                requests.append(request)
            }
        }
    }

    @ObservationIgnored private let updates: AsyncStream<TailscaleCheckEvent>.Continuation
    @ObservationIgnored private var consumer: Task<Void, Never>?

    public init() {
        let (stream, continuation) = AsyncStream<TailscaleCheckEvent>.makeStream()
        updates = continuation
        consumer = Task { [weak self] in
            for await event in stream {
                self?.apply(event)
            }
        }
    }

    isolated deinit {
        updates.finish()
        consumer?.cancel()
    }

    private func apply(_ event: TailscaleCheckEvent) {
        switch event {
        case .waiting(let prompt):
            if let index = prompts.firstIndex(where: { $0.id == prompt.id }) {
                prompts[index] = prompt
            } else {
                prompts.append(prompt)
            }
        case .ended(let id):
            prompts.removeAll { $0.id == id }
        }
    }

    /// 交給主機通道(`SSHHostChannel(tailscaleCheck:)`)的回報。
    public nonisolated var observer: TailscaleCheckObserver {
        { [updates] event in updates.yield(event) }
    }

    /// 不等了:收起指定那一台的提示，並請它的主機通道關掉連線(等待中的指令以「已取消」結束)。
    public func cancel(_ endpoint: SSHEndpoint?) async {
        let cancelled = prompts.filter { $0.endpoint == endpoint }
        prompts.removeAll { $0.endpoint == endpoint }
        for prompt in cancelled {
            await prompt.cancel()
        }
    }
}

extension TailscaleCheckRequest {
    /// 提示上寫的主機名稱:已存的主機用使用者取的名稱,還在新增(沒存過這個位址)的顯示位址。
    public static func hostName(for endpoint: SSHEndpoint?, among hosts: [HostConfiguration]) -> String {
        guard let endpoint else { return String(localized: "Demo Host") }
        let names = hosts
            .filter { host in host.connections.contains { $0.connection.ssh?.endpoint == endpoint } }
            .map(\.name)
        guard names.isEmpty else { return names.formatted(.list(type: .and)) }
        return endpoint.port == 22 ? endpoint.host : "\(endpoint.host):\(endpoint.port)"
    }
}
