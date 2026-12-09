import Foundation
@testable import PurrdrFeatures
import Testing

/// 說明主題目錄(#1153、spec #1152):「!」鈕開的說明頁內容集中在 `HelpTopic`(en 是 key、zh-Hant 在 String Catalog)。
/// 每個主題 en/zh-Hant 齊全、沒有孤兒(沒人用的主題),準則 (b)(c) 的文案不進目錄。
@Suite("說明主題目錄")
struct HelpTopicCatalogTests {
    @Test("目錄不是空的,每個主題都有標題與至少一段內容")
    func everyTopicHasContent() {
        #expect(!HelpTopic.allCases.isEmpty)
        for topic in HelpTopic.allCases {
            #expect(!topic.title.key.isEmpty, "\(topic) 沒有標題")
            #expect(!topic.paragraphs.isEmpty, "\(topic) 沒有內容")
        }
    }

    @Test("每個主題的標題與每一段在 String Catalog 都有繁體中文(en 是 key)")
    func everyTopicIsTranslated() throws {
        let entries = Dictionary(uniqueKeysWithValues: try StringCatalogTests.entries().map { ($0.key, $0) })
        for topic in HelpTopic.allCases {
            for resource in [topic.title] + topic.paragraphs {
                let entry = entries[resource.key]
                #expect(entry != nil, "\(topic):catalog 缺 key「\(resource.key)」(跑 scripts/strings.sh sync)")
                #expect(entry?.chinese.contains { !$0.isEmpty } == true, "\(topic):「\(resource.key)」缺繁體中文")
            }
        }
    }

    @Test("主題 rawValue 不重複,且是 identifier 片段(小寫開頭英數)")
    func identifiersAreUnique() {
        let raws = HelpTopic.allCases.map(\.rawValue)
        #expect(Set(raws).count == raws.count)
        for raw in raws { #expect(raw.wholeMatch(of: /[a-z][A-Za-z0-9]*/) != nil, "\(raw)") }
    }

    @Test("沒有孤兒:每個主題至少被一個畫面用到(HelpInfoButton／helpSheet,目錄檔以外)")
    func noOrphanTopics() {
        let files = SourceScan.files(.features).filter { $0.name != "HelpTopic.swift" }
        for topic in HelpTopic.allCases {
            let used = files.contains { $0.contains(".\(topic.rawValue)") && ($0.contains("HelpInfoButton(") || $0.contains("helpSheet(")) }
            #expect(used, "主題 \(topic) 沒有任何畫面用它(孤兒);不用就從目錄刪掉")
        }
    }

    @Test("準則 (b) 法規必須就地揭露:訂閱與使用條款不收進說明目錄")
    func legallyRequiredDisclosureStaysInPlace() {
        let keys = HelpTopic.allCases.flatMap { [$0.title] + $0.paragraphs }.map(\.key)
        for key in keys {
            #expect(!key.localizedCaseInsensitiveContains("auto-renew"), "訂閱條款(App Store 3.1.2)要原位保留,不進說明頁:\(key)")
            #expect(!key.localizedCaseInsensitiveContains("Terms of Use"), "使用條款要原位保留:\(key)")
        }
    }

    @Test("準則 (c) 主機上要做的步驟不進說明頁:目錄內容沒有可拷貝的指令")
    func hostStepsStayInPlace() {
        for topic in HelpTopic.allCases {
            for paragraph in topic.paragraphs {
                #expect(!paragraph.key.contains("herdr ") && !paragraph.key.contains("purrdr-host-service") && !paragraph.key.contains("curl "),
                        "\(topic):主機上的指令要原位保留(一步一句、可拷貝),不放說明頁")
            }
        }
    }
}
