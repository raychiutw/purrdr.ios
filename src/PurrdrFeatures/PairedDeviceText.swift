import Foundation
import PurrdrCore

package enum PairedDeviceText {
    package static func lines(for device: PairedDeviceRecord) -> [String] {
        [detail(device), authorization(device), PairedDeviceConnection.text(for: device)].compactMap { $0 }
    }

    package static func title(for devices: [PairedDeviceRecord]) -> String {
        if devices.count == 1, let device = devices.first { return String(localized: "Clear the authorization for “\(device.name)”?") }
        return String(localized: "Clear the authorizations for \(devices.count) devices?")
    }

    package static func message(for devices: [PairedDeviceRecord]) -> String {
        let isSingle = devices.count == 1
        var paragraphs = devices.map { device in
            ([device.name] + confirmationLines(for: device)).joined(separator: "\n")
        }
        if devices.contains(where: \.isConnected) {
            paragraphs.append(isSingle
                ? String(localized: "It’s connected right now and will be disconnected.")
                : String(localized: "Some of these devices are connected right now and will be disconnected."))
        }
        paragraphs.append(isSingle
            ? String(localized: "That device can’t connect to this host until it’s paired again.")
            : String(localized: "These devices can’t connect to this host until they’re paired again."))
        return paragraphs.joined(separator: "\n\n")
    }

    private static func confirmationLines(for device: PairedDeviceRecord) -> [String] {
        [authorization(device), PairedDeviceConnection.text(for: device)].compactMap { $0 }
    }

    private static func authorization(_ device: PairedDeviceRecord) -> String? {
        device.authorizedTransport.map { String(localized: "Authorized using \(PairedDeviceConnection.name($0))") }
    }

    private static func detail(_ device: PairedDeviceRecord) -> String {
        var parts: [String] = []
        if device.isCurrentDevice { parts.append(String(localized: "This Device")) }
        if device.isReadOnly { parts.append(String(localized: "Read-Only")) }
        parts.append(String(localized: "Paired \(device.pairedAt.formatted(date: .abbreviated, time: .omitted))"))
        return parts.joined(separator: " · ")
    }
}
