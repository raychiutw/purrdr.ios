import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 主機清單提供給主機挑選鈕的選項與各畫面開在挑選的電腦上(#245)。
@MainActor
@Suite("主機挑選鈕的主機")
struct HostPickerHostsTests {
    static let ssh = HostConfiguration(name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"))
    static let https = HostConfiguration(name: "Box", hostService: HostServiceAddress("box.tail1234.ts.net")!)

    static func model(pickerStore: any HostPickerStore = InMemoryHostPickerStore()) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [ssh, https]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostPicker: pickerStore,
            hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore(tokens: [https.id: "token-saved"])),
            makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    @Test("登入 Shell 與檔案只列支援的主機：SSH 主機，不列 HTTPS 主機(Demo 模式外也不列範例主機)")
    func shellToolsListOnlySupportedHosts() {
        let model = Self.model()

        for scope in HostPickerScope.allCases {
            #expect(model.screens.hostPicker(for: scope).options.map(\.name) == ["Studio"])
        }
    }

    @Test("選取中主機是 HTTPS 主機時，「⋯」仍有登入 Shell 與檔案(挑選鈕能選其他台)")
    func shellToolsOfferedWhileHTTPSHostSelected() {
        let model = Self.model()
        model.select(.host(Self.https.id))

        #expect(model.anyHostSupportsShell)
    }

    @Test("新增聊天列出所有主機(依名稱排序，與主機清單一致;Demo 模式外不列範例主機)")
    func newChatListsEveryHost() {
        let model = Self.model()

        #expect(model.screens.newChatHostPicker().options.map(\.name) == ["Box", "Studio"])
    }

    @Test("登入 Shell 換電腦不改選取中主機，下次打開選回同一台")
    func pickingKeepsSelectedHost() {
        let garage = HostConfiguration(name: "Garage", endpoint: SSHEndpoint(host: "garage-mac", username: "ray"))
        let store = MemoryHostStore()
        store.hosts = [Self.ssh, garage]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        model.select(.host(Self.ssh.id))

        model.screens.hostPicker(for: .loginShell).select(.host(garage.id))

        #expect(model.selection == .host(Self.ssh.id))
        #expect(model.screens.hostPicker(for: .loginShell).selection == .host(garage.id))
        #expect(model.screens.hostPicker(for: .files).selection == .host(Self.ssh.id))
    }

    @Test("登入 Shell 與檔案開在挑選的電腦上(標題是那台主機)")
    func toolsOpenOnPickedHost() {
        let model = Self.model()
        model.select(.host(Self.ssh.id))

        #expect(model.member(for: .demo).loginShell().title == "Demo")
        #expect(model.member(for: .demo).folderBrowser().hostName == "Demo")
    }

    @Test("「⋯」的新增聊天預設聊天列表目前篩選的主機(#244);篩選所有主機時用選取中主機")
    func newChatFollowsListHostFilter() {
        let model = Self.model()
        model.select(.host(Self.ssh.id))
        #expect(model.screens.newChatHostPicker().selection == .host(Self.ssh.id))

        model.agentList.currentHost = .host(Self.https.id)
        #expect(model.screens.newChatHostPicker().selection == .host(Self.https.id))

        model.agentList.currentHost = nil
        #expect(model.screens.newChatHostPicker().selection == .host(Self.https.id))
    }

    @Test("聊天列表篩選選某台主機時設成選取中主機;選回所有主機時選取中主機不變")
    func listHostFilterSelectsHost() {
        let model = Self.model()
        model.select(.host(Self.ssh.id))

        model.agentList.currentHost = .host(Self.https.id)
        #expect(model.selection == .host(Self.https.id))

        model.agentList.currentHost = nil
        #expect(model.selection == .host(Self.https.id))
    }
}
