import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 帶中繼欄位的配對 QR code(#1045):入口可用就直接進中繼配對(掃一次、連線中、等核准、完成);
/// 不可用(沒登入、沒開通)就說明原因,給一個下一步——不靜默落到 HTTPS 頁、不消耗配對碼。
struct RelayImportScreen: View {
    let decision: RelayImportDecision
    let make: () -> RelayPairingModel?
    let onSaved: (HostConfiguration) -> Void
    let onSignIn: () -> Void
    let onOtherMethods: () -> Void
    @State private var model: RelayPairingModel?
    @State private var started = false

    var body: some View {
        switch decision {
        case .pair(let invitation):
            pairing(invitation)
        case .blocked(let problem):
            RelayImportBlockedView(problem: problem, onSignIn: onSignIn, onOtherMethods: onOtherMethods)
        case .notRelay:
            EmptyView()
        }
    }

    @ViewBuilder
    private func pairing(_ invitation: RelayPairingInvitation) -> some View {
        if let model {
            RelayPairingView(model: model, onSaved: onSaved)
        } else if started {
            // 這個組合沒有中繼執行設定。
            RelayImportBlockedView(problem: .notReady, onSignIn: onSignIn, onOtherMethods: onOtherMethods)
        } else {
            ProgressView()
                .task {
                    guard !started else { return }
                    started = true
                    let created = make()
                    model = created
                    created?.begin(invitation)
                }
        }
    }
}

/// 中繼入口用不了時的說明頁:原因加一到兩步,一個主要動作(登入,或改用 HTTPS 或 SSH)。
struct RelayImportBlockedView: View {
    let problem: RelayPairingProblem
    let onSignIn: () -> Void
    let onOtherMethods: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(verbatim: problem.headline)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                ForEach(Array(problem.steps.enumerated()), id: \.offset) { _, step in
                    Text(verbatim: step)
                        .multilineTextAlignment(.center)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("relayImport.blocked")
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        .appScrollTopEdge()
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if problem == .signInRequired {
                    Button {
                        onSignIn()
                    } label: {
                        Text("Sign In")
                    }
                    .primaryInlineButton()
                    .accessibilityIdentifier("relayImport.signIn")
                    Button {
                        onOtherMethods()
                    } label: {
                        Text("Pair with HTTPS or SSH")
                    }
                    .secondaryInlineButton()
                    .accessibilityIdentifier("relayImport.otherMethods")
                } else {
                    Button {
                        onOtherMethods()
                    } label: {
                        Text("Pair with HTTPS or SSH")
                    }
                    .primaryInlineButton()
                    .accessibilityIdentifier("relayImport.otherMethods")
                }
            }
            .padding(14)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Add Host")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
