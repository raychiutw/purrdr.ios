import Foundation
import Observation
import PurrdrCore

/// 移動與複製的目的地挑選(#1141、spec #1131 故事 14、15):只列允許的根目錄與其中的資料夾(`files.roots`、`files.list`),
/// 從目前的資料夾開始,可往下一層或回上一層;上一層不在允許的根目錄內時回到根目錄清單。目的地一定在這台主機的允許根目錄內。
@MainActor
@Observable
public final class FileDestinationPickerModel {
    public enum Phase: Equatable {
        case loading
        /// 根目錄清單(`path` 是 `nil`)。
        case roots([HostFilesRoot])
        /// 一個資料夾裡的子資料夾名稱。
        case folders([String])
        case failed(String)
    }

    /// 正在看的資料夾;`nil` 是根目錄清單(還不能選)。
    public private(set) var path: String?
    public private(set) var phase: Phase = .loading

    private let files: any HostFileManaging
    private var generation = 0
    /// 一次最多讀幾頁(子資料夾很多時也不無限讀)。
    private static let maximumPages = 20

    public init(files: any HostFileManaging, start: String?) {
        self.files = files
        path = start
    }

    /// 可以把目前這一層當作目的地。
    public var canChoose: Bool { path != nil }

    public var title: String {
        guard let path else { return String(localized: "Allowed Folders") }
        return HostPathSyntax.isRoot(path) ? path : (HostPathSyntax.lastComponent(path).map(String.init) ?? path)
    }

    public func load() async {
        if let path { await list(path) } else { await loadRoots() }
    }

    /// 進到子資料夾。
    public func open(_ name: String) async {
        guard let path else { return }
        await list(HostPathSyntax.appending(name, to: path))
    }

    /// 進到根目錄清單裡的一個根目錄。
    public func open(root: HostFilesRoot) async { await list(root.path) }

    /// 回上一層;已在根目錄(或上一層不在允許範圍內)時回到根目錄清單。
    public func goUp() async {
        guard let path else { return }
        guard let parent = HostPathSyntax.parent(of: path) else {
            await loadRoots()
            return
        }
        await list(parent, fallbackToRoots: true)
    }

    private func loadRoots() async {
        generation += 1
        let generation = generation
        phase = .loading
        do {
            let roots = try await files.filesRoots().roots
            guard self.generation == generation else { return }
            path = nil
            phase = .roots(roots)
        } catch {
            guard self.generation == generation else { return }
            phase = .failed(FolderBrowserModel.message(for: error))
        }
    }

    private func list(_ target: String, fallbackToRoots: Bool = false) async {
        generation += 1
        let generation = generation
        phase = .loading
        do {
            var names: [String] = []
            var cursor: String?
            for _ in 0..<Self.maximumPages {
                let page = try await files.filesList(path: target, cursor: cursor, limit: nil)
                names += page.entries.filter(\.isDirectory).map(\.name)
                cursor = page.nextCursor
                if cursor == nil { break }
            }
            guard self.generation == generation else { return }
            path = target
            phase = .folders(names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        } catch {
            guard self.generation == generation else { return }
            if fallbackToRoots, case HostFileManagementError.outOfScope = error {
                await loadRoots()
                return
            }
            phase = .failed(FolderBrowserModel.message(for: error))
        }
    }
}
