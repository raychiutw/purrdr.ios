#if os(iOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import SwiftUI
import Testing
import UIKit

/// 終端機頂端「這個 Agent 正在等你」接在導覽列下方:深淺跟終端機配色走,不跟 App 外觀(#1608)。
@MainActor
@Suite("來源終端機的等待橫幅")
struct SourceTerminalBannerTests {
    private static func image(colors id: String, app: ColorScheme) throws -> Data {
        let suite = "SourceTerminalBannerTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(id, forKey: TerminalColorPreference.storageKey)
        let renderer = ImageRenderer(
            content: SourceTerminalBanner(prompt: .card) {}
                .frame(width: 390)
                .defaultAppStorage(defaults)
                .environment(\.colorScheme, app))
        return try #require(renderer.uiImage?.pngData())
    }

    @Test("深淺跟終端機配色走", arguments: [TerminalColorScheme.defaultID, "light"])
    func followsTerminalColors(_ id: String) throws {
        #expect(try Self.image(colors: id, app: .light) == Self.image(colors: id, app: .dark))
    }

    @Test("深色配色與淺色配色的橫幅不同")
    func darkAndLightDiffer() throws {
        #expect(try Self.image(colors: TerminalColorScheme.defaultID, app: .light) != Self.image(colors: "light", app: .light))
    }
}
#endif
