import Foundation
import Observation
import PurrdrCore

/// 終端機「選取文字」的文字來源(#896)。
public enum TerminalTextSource: Equatable, Sendable {
    /// 本機模擬器的 buffer(歷史加畫面):登入 Shell,以及主機認得重播的 Pane 終端機。
    case localBuffer
    /// 主機的 `pane.read`:主機不認得重播,本機沒有歷史,只能問主機。
    case hostRead

    /// 主機認得重播(重播已畫進本機 scrollback)取本機 buffer,不認得退回主機。
    public static func resolve(replayRecognized: Bool) -> TerminalTextSource {
        replayRecognized ? .localBuffer : .hostRead
    }
}

/// 有「選取文字」的終端機 model(Pane 終端機與登入 Shell)。
@MainActor
public protocol TerminalTextSelecting: AnyObject {
    var textSource: TerminalTextSource { get }
    /// `textSource == .hostRead` 時向主機讀文字。
    func readHostText() async throws -> String
}

/// 「選取文字」頁的 model:依來源取得整份文字,頁面唯讀、可自由選取與複製。
@MainActor
@Observable
public final class SelectableTextModel {
    public private(set) var text: String?
    public private(set) var error: DisplayedError?
    public private(set) var isLoading = true

    private let source: any TerminalTextSelecting
    /// 取本機 buffer 的文字(由畫面提供,因為模擬器在 Features)。
    private let localText: @MainActor () -> String

    public init(source: any TerminalTextSelecting, localText: @escaping @MainActor () -> String) {
        self.source = source
        self.localText = localText
    }

    public func load() async {
        isLoading = true
        error = nil
        switch source.textSource {
        case .localBuffer:
            text = localText()
        case .hostRead:
            do {
                text = try await source.readHostText()
            } catch {
                self.error = DisplayedError(error: error)
            }
        }
        isLoading = false
    }
}
