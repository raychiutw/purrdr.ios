import Foundation
import PurrdrCore
import SwiftUI

/// 一台主機有多種連線方式時,目前走哪一條(purrdr.ios#899、spec #890 C2)。
///
/// 撥號順序、冷卻與探測規則在核心的 `ConnectionPathSelector`;這裡只記每台主機「目前的路徑」,
/// 並把它換成連線用的設定(`effective`:目前路徑排第一,其餘維持原順序)。只有一種連線方式的主機什麼都不做。
@MainActor
final class HostConnectionPaths {
    private var selectors: [UUID: ConnectionPathSelector] = [:]
    private var active: [UUID: HostConfiguration.ConnectionMethod] = [:]
    private var switchReasons: [UUID: any Error] = [:]
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    /// 這台主機目前走的連線方式;沒記過或已不在設定裡就是主要連線方式。
    func activeMethod(of host: HostConfiguration) -> HostConfiguration.ConnectionMethod {
        if let method = active[host.id], host.connection(for: method) != nil { return method }
        return host.connectionMethod
    }

    /// 連線用的設定:目前路徑排第一。只有一種連線方式時原樣交回。
    func effective(_ host: HostConfiguration) -> HostConfiguration {
        guard !host.alternateConnections.isEmpty else { return host }
        return host.reordered([activeMethod(of: host)])
    }

    /// 有備用連線方式、才有路徑可以選。
    func hasAlternatives(_ host: HostConfiguration) -> Bool { !host.alternateConnections.isEmpty }

    /// 主機刪除、或使用者重排後(目前路徑從新的順序重新開始)忘掉。
    func forget(_ id: UUID) {
        active[id] = nil
        selectors[id] = nil
        switchReasons[id] = nil
    }

    /// 上一次換路時,原本那條路徑為什麼讀不到(取走後清掉);換路的畫面說明用(#980)。
    func takeSwitchReason(of id: UUID) -> (any Error)? {
        let reason = switchReasons[id]
        switchReasons[id] = nil
        return reason
    }

    /// 檢查一次。`isFailing` 是這條連線現在讀不到:依順序重撥(失敗的路徑進冷卻),通了的那條成為目前路徑;
    /// 連得上時只探測更優先的路徑(每 60 秒一次),通了才換。
    /// - Returns: 目前路徑換了才回傳新的連線方式;呼叫端這時才丟掉舊連線,探測期間舊連線不動。
    func evaluate(
        host: HostConfiguration, isFailing: Bool, probe: @escaping ConnectionPathSelector.Attempt
    ) async -> HostConfiguration.ConnectionMethod? {
        guard hasAlternatives(host) else { return nil }
        let current = activeMethod(of: host)
        let selector = selector(for: host.id)
        await selector.adopt(current)
        let chosen: HostConfiguration.ConnectionMethod?
        var currentFailure: (any Error)?
        if isFailing {
            // 先探測目前這條路:認證失敗、主機身分變更這類原因不換路;探測通了表示不是路徑的問題,也不換。
            if let currentPath = host.connection(for: current) {
                do {
                    try await probe(currentPath)
                    return nil
                } catch {
                    if ConnectionPathFailure.blocksFallback(error) { return nil }
                    currentFailure = error
                }
            }
            await selector.reportFailure(of: current, error: currentFailure)
            chosen = try? await selector.dial(paths: host.connections, attempt: probe).method
        } else {
            chosen = await selector.probeBetterPath(paths: host.connections, attempt: probe)?.method
        }
        guard let chosen, chosen != current else { return nil }
        active[host.id] = chosen
        switchReasons[host.id] = currentFailure
        return chosen
    }

    private func selector(for id: UUID) -> ConnectionPathSelector {
        if let existing = selectors[id] { return existing }
        let created = ConnectionPathSelector(now: now)
        selectors[id] = created
        return created
    }
}

/// 探測一條路徑時「這條路在這支裝置還不能用」(例如 HTTPS 還沒配對):不是認證失敗,不擋換路。
enum ConnectionPathProbeError: Error, Equatable {
    case notPairedOnThisDevice
}

extension HostConfiguration.ConnectionMethod {
    /// 連線方式的顯示名稱(「目前經 …」與連線順序列用)。
    var pathTitle: String {
        switch self {
        case .tailscaleSSH: String(localized: "Tailscale SSH")
        case .openSSH: String(localized: "SSH")
        case .https: String(localized: "HTTPS")
        case .relay: String(localized: "Relay Mode")
        }
    }
}

/// 主機首頁的「連線順序」區(#899):有兩種以上連線方式時列出,可調整順序、移除備用的。
/// 新增另一種連線方式:再把這台電腦加一次(app 認出是同一台會問要不要合併)。
struct ConnectionOrderSection: View {
    let hosts: HostsModel
    let hostID: UUID

    var body: some View {
        let methods = hosts.connectionMethods(of: hostID)
        if methods.count > 1 {
            Section {
                ForEach(Array(methods.enumerated()), id: \.element) { index, method in
                    HStack {
                        Text(verbatim: method.pathTitle)
                        Spacer()
                        Menu {
                            if index > 0 {
                                Button("Move Up") { hosts.moveConnection(method, by: -1, of: hostID) }
                            }
                            if index < methods.count - 1 {
                                Button("Move Down") { hosts.moveConnection(method, by: 1, of: hostID) }
                            }
                            if index > 0 {
                                Button("Remove", role: .destructive) { hosts.removeConnection(method, of: hostID) }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel(Text("Options for \(method.pathTitle)"))
                        .accessibilityIdentifier("hosts.paths.menu.\(method.rawValue)")
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hosts.paths.row.\(method.rawValue)")
                }
            } header: {
                Text("Connection Order")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Purrdr tries these from top to bottom. To add another way to connect, add this computer again.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }
}
