import PurrdrDesign
import SwiftUI

extension View {
    /// 主機要求 Tailscale SSH 重新驗證時，在畫面底部顯示驗證提示(哪一台、開啟驗證頁、取消等待)。
    /// `hosts` 是 `nil` 時不畫。
    func tailscaleCheckPrompt(_ hosts: HostsModel?) -> some View {
        modifier(TailscaleCheckPromptModifier(hosts: hosts))
    }
}

private struct TailscaleCheckPromptModifier: ViewModifier {
    let hosts: HostsModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let requests = hosts?.tailscaleCheck.requests ?? []
        content
            .safeAreaInset(edge: .bottom) {
                if !requests.isEmpty {
                    // 多台同時要求、最大字級時放不下就捲動。
                    ViewThatFits(in: .vertical) {
                        cards(requests)
                        ScrollView { cards(requests) }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: requests)
    }

    private func cards(_ requests: [TailscaleCheckRequest]) -> some View {
        VStack(spacing: 8) {
            ForEach(requests) { request in
                TailscaleCheckCard(
                    hostName: TailscaleCheckRequest.hostName(for: request.endpoint, among: hosts?.hosts ?? []), url: request.url
                ) { Task { await hosts?.tailscaleCheck.cancel(request.endpoint) } }
            }
        }
        // 浮在任意內容上,不在任何清單或頁面容器裡(#1592)。
        .appContainer(.floating)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

extension EnvironmentValues {
    /// 打斷出口畫 Tailscale 登入提示要的主機清單。
    @Entry var tailscaleCheckHosts: HostsModel?
}

/// 驗證提示卡(內容層，不用 Liquid Glass)。連線中的具體描述 + 可取消(HIG Progress indicators)。
struct TailscaleCheckCard: View {
    let hostName: String
    let url: URL?
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Sign In to Tailscale")
                    .font(.headline)
            } icon: {
                Image(systemName: "person.badge.key")
            }
            .accessibilityAddTraits(.isHeader)
            if url != nil {
                Text("“\(hostName)” asks you to sign in to Tailscale again. Purrdr continues on its own after you sign in.")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Waiting for sign-in…")
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
                .accessibilityElement(children: .combine)
            } else {
                // 主機給的網址不是官方的(自架控制伺服器,或有人冒充):不能從這裡登入,也不打開。
                Group {
                    Text("“\(hostName)” asks you to sign in, but the address it gave isn’t Tailscale’s official one, so you can’t sign in from here.")
                    Text("If you use your own Tailscale control server, sign in another way.")
                }
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
                .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack(alignment: .leading) { buttons }
            }
        }
        .guideCard()
        // 容器自己是一個元素，裡面的按鈕保留各自的 identifier(否則容器的 identifier 會蓋掉它們)。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tailscaleCheck.prompt")
    }

    @ViewBuilder
    private var buttons: some View {
        if let url {
            Link(destination: url) {
                Label("Open Sign-In Page", systemImage: "safari")
            }
            .primaryInlineButton()
            .accessibilityHint("Opens the Tailscale sign-in page for “\(hostName)” in your browser.")
            .accessibilityIdentifier("tailscaleCheck.open")
        }
        Button("Cancel", role: .cancel, action: cancel)
            .secondaryInlineButton()
            .accessibilityHint("Stops connecting to “\(hostName)”.")
            .accessibilityIdentifier("tailscaleCheck.cancel")
    }
}
