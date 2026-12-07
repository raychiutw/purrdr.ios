import Foundation
import PurrdrAgentFeatures
import Testing

/// #1020:主機設定項共用「讀取」協定與集中登記。新增設定項只要符合 `HostSettingModel`、放進登記表,
/// 下拉重新整理與詳細頁補讀就自動涵蓋。
@MainActor
@Suite("主機設定項:共用讀取協定與登記", .timeLimit(.minutes(1)))
struct HostSettingModelRegistryTests {
    @MainActor
    final class StubModel: HostSettingModel {
        var needsLoad: Bool
        private(set) var refreshes = 0

        init(needsLoad: Bool) {
            self.needsLoad = needsLoad
        }

        func refresh() async {
            refreshes += 1
            needsLoad = false
        }
    }

    @Test("refreshAll 讀每一個設定項")
    func refreshAllReadsEveryModel() async {
        let first = StubModel(needsLoad: false)
        let second = StubModel(needsLoad: true)
        let registry = HostSettingModels([first, second])
        await registry.refreshAll()
        #expect(first.refreshes == 1)
        #expect(second.refreshes == 1)
    }

    @Test("loadIfNeeded 只補讀還沒讀過的")
    func loadIfNeededSkipsLoaded() async {
        let loaded = StubModel(needsLoad: false)
        let pending = StubModel(needsLoad: true)
        let registry = HostSettingModels([loaded, pending])
        await registry.loadIfNeeded()
        #expect(loaded.refreshes == 0)
        #expect(pending.refreshes == 1)
    }

    @Test("三個既有設定項都符合協定")
    func existingModelsConform() {
        let types: [Any.Type] = [ClaudeHooksSettingsModel.self, AntigravityHooksSettingsModel.self, CodexPaneTitleSettingsModel.self]
        for type in types {
            #expect(type is any HostSettingModel.Type)
        }
    }
}
