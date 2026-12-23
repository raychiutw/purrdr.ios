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
