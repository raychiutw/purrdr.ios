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

    /// 正在讀別的資料夾:`phase` 留著目前的內容,結果到了才換。
    public var isLoading: Bool { reading.isLoading }

    private let files: any HostFileManaging
    private let reading = FolderReading()
    /// 允許的根目錄(第一次讀到後留著):路徑列從包含目前資料夾的那個根目錄開始。
    private var roots: [HostFilesRoot] = []
    /// 一次最多讀幾頁(子資料夾很多時也不無限讀)。
    private static let maximumPages = 20

    public init(files: any HostFileManaging, start: String?) {
        self.files = files
        path = start
    }

    /// 可以把目前這一層當作目的地(列得出來的資料夾)。
    public var canChoose: Bool {
        if case .folders = phase { return path != nil }
        return false
    }

    /// 等進行中的讀取結束(剛點進一個資料夾就按確認時,目的地是點進去的那個)。
    func settle() async { await reading.settle() }

    /// 路徑列:從允許的根目錄到目前的資料夾;範圍外的上層不列。
    public var breadcrumbs: [FolderBreadcrumb] {
        let trail = FolderBreadcrumb.trail(to: path, home: nil)
        let start = trail.lastIndex { crumb in roots.contains { HostPathSyntax.isSameFolder($0.path, crumb.path) } }
        return start.map { Array(trail[$0...]) } ?? Array(trail.suffix(1))
    }

    /// 點路徑列的一段。
    public func go(to crumb: FolderBreadcrumb) async {
        guard crumb.path != path else { return }
        await list(crumb.path)
    }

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

    /// 回上一層;已在允許的根目錄(或上一層不在允許範圍內)時回到根目錄清單。
    public func goUp() async {
        guard let path else { return }
        guard let parent = HostPathSyntax.parent(of: path), !roots.contains(where: { HostPathSyntax.isSameFolder($0.path, path) }) else {
            await loadRoots()
            return
        }
        await list(parent, fallbackToRoots: true)
    }

    /// 一次讀取的結果。
    private enum Page: Sendable {
        case roots([HostFilesRoot])
        case folders([String], roots: [HostFilesRoot])
    }

    private func loadRoots() async {
        let files = files
        await read(target: nil) { .roots(try await files.filesRoots().roots) }
    }

    private func list(_ target: String, fallbackToRoots: Bool = false) async {
        let files = files
        let known = roots
        await read(target: target) {
            do {
                var names: [String] = []
                var cursor: String?
                for _ in 0..<Self.maximumPages {
                    let page = try await files.filesList(path: target, cursor: cursor, limit: nil)
                    names += page.entries.filter(\.isDirectory).map(\.name)
                    cursor = page.nextCursor
                    if cursor == nil { break }
                }
                // 根目錄只影響路徑列的起點:讀不到時路徑列只列目前的資料夾,不擋挑選。
                let roots = known.isEmpty ? (try? await files.filesRoots().roots) ?? [] : known
                return .folders(names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, roots: roots)
            } catch HostFileManagementError.outOfScope where fallbackToRoots {
                return .roots(try await files.filesRoots().roots)
            }
        }
    }

    private func read(target: String?, _ operation: @escaping @MainActor () async throws -> Page) async {
        await reading.read(operation) { [self] result in
            switch result {
            case .success(.roots(let list)):
                roots = list
                path = nil
                phase = .roots(list)
            case .success(.folders(let names, let list)):
                roots = list
                path = target
                phase = .folders(names)
            case .failure(let error):
                path = target
                phase = .failed(FolderBrowserModel.message(for: error))
            }
        }
    }
}
