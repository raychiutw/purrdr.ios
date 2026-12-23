import SwiftUI

struct ConnectionCancelButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button("Cancel", action: action)
            .barSecondaryButton()
            .accessibilityIdentifier(identifier)
    }
}

struct SameNetworkNotice: View {
    var body: some View {
        Text("This address only works on the same network as the host. To connect away from home too, use Relay Mode, or enter a public IP or domain name.")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("hostEditor.sameNetworkOnly")
    }
}
