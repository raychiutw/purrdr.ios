import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增 SSH 主機時檢查主機服務並徵求安裝同意(#778、ADR-0018):存好主機後多一頁,裝好或本來就有才到完成頁。
@MainActor
@Suite("新增主機引導：主機服務")
struct AddHostGuideHostServiceTests {
    typealias Host = HostServiceInstallModelTests.Host
    typealias Answer = HostServiceInstallModelTests.Answer

    static func savedGuide(host: Host?, attach: Bool = true) async throws -> (AddHostGuideModel, before: [AddHostGuideModel.Step]) {
        let model = AddHostGuideModelTests.model(factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        if attach, let host {
            model.attachHostServiceInstaller { _ in HostServiceInstaller(execute: { host.execute($0) }) }
        }
        AddHostGuideModelTests.atDetails(model)
        await model.testConnection()
        let before = model.pages
        _ = try #require(model.save())
        return (model, before)
    }

    @Test("存好 SSH 主機後先到主機服務那一頁,不直接完成;主機還沒收到任何寫入")
    func savedSSHHostAsksAboutHostService() async throws {
        let host = Host { _ in Answer(stderr: "command not found", exitCode: 127) }

        let (model, before) = try await Self.savedGuide(host: host)

        #expect(model.step == .hostService)
        #expect(model.pages == before + [.hostService])
        #expect(!model.canGoBack)
        await model.hostServiceInstall?.check()
        #expect(model.hostServiceInstall?.phase == .needsConsent)
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("同意並裝好後才能到完成頁")
    func finishesAfterInstall() async throws {
        let host = Host { command in
            command == HostServiceCommand.install
                ? Answer(stdout: HostServiceInstallModelTests.installSucceeded) : Answer(stderr: "command not found", exitCode: 127)
        }
        let (model, before) = try await Self.savedGuide(host: host)

        model.completeHostService()
        #expect(model.step == .hostService, "還沒裝好不能完成")

        await model.hostServiceInstall?.check()
        await model.hostServiceInstall?.agree()
        model.completeHostService()

        #expect(model.step == .finished)
        #expect(model.pages == before + [.hostService, .finished])
    }

    @Test("主機本來就有夠新的主機服務:直接可以完成")
    func existingHostServiceCompletes() async throws {
        let required = HostServiceFeature.highestRequiredVersion
        let host = Host { _ in Answer(stdout: "installed: \(required)\n") }
        let (model, _) = try await Self.savedGuide(host: host)

        await model.hostServiceInstall?.check()
        model.completeHostService()

        #expect(model.step == .finished)
    }

    @Test("沒有接上安裝器(Demo、測試)時照舊直接完成")
    func withoutInstallerFinishesDirectly() async throws {
        let (model, before) = try await Self.savedGuide(host: nil, attach: false)

        #expect(model.step == .finished)
        #expect(model.hostServiceInstall == nil)
        #expect(model.pages == before + [.finished])
    }
}
