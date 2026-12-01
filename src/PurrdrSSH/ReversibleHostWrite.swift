import Foundation
import PurrdrCore

/// 可還原的主機寫入(ADR-0002)。會寫入主機的功能(Claude 方案用量、主題、Codex 啟動器、推播外掛…)都經過這裡：
///
/// - **安裝**:一次往返讀使用者檔案與安裝紀錄，交給功能算出新內容，再一次往返以 compare-and-swap 寫入
///   (讀取之後檔案被改過就整批不寫)。安裝紀錄記下每個使用者檔案安裝前的內容;重複安裝沿用第一次的紀錄。
/// - **還原**:使用者檔案仍是安裝寫入的樣子 → 換回安裝前的內容(原本不存在就刪除),與安裝前完全相同;
///   安裝後使用者又改過 → 交給功能的 `merge` 只撤掉自己的修改。最後移除 `~/.purrdr/<id>/`。
///
/// 是否徵得同意由呼叫端(畫面 model)負責，見 `HostWriteConsentStore`。
public struct ReversibleHostWrite: Sendable {
    public let feature: HostWriteFeature
    let files: HostFiles

    public init(channel: any HostChannel, feature: HostWriteFeature) {
        self.feature = feature
        files = HostFiles(channel: channel)
    }

    /// 讀使用者檔案、安裝紀錄與 `extra`(例如功能自己的資料檔)。
    public func inspect(also extra: [HostPath] = []) async throws -> HostWriteInspection {
        let directories = feature.createsParentDirectories ? feature.parentDirectories : []
        let read = try await files.read(feature.userFiles + [feature.journalPath] + directories + extra)
        let journal: HostWriteJournal?
        switch read[feature.journalPath] {
        case .file(let data, _)?:
            guard let decoded = try? JSONDecoder().decode(HostWriteJournal.self, from: data) else {
                throw HostWriteError.unreadableJournal(feature.journalPath)
            }
            journal = decoded
        default:
            journal = nil
        }
        return HostWriteInspection(read: read, journal: journal)
    }

    /// 安裝。`plan` 拿到目前的主機狀態，回傳要寫的內容;它丟出的錯誤原樣傳出(例如設定檔不是合法 JSON)。
    ///
    /// - Parameter extra: 同一次讀取時一起讀的檔案(例如功能自己的紀錄檔),放在 `inspection.read` 裡。
    public func install(also extra: [HostPath] = [], _ plan: (HostWriteInspection) throws -> HostWritePlan) async throws {
        let inspection = try await inspect(also: extra)
        let plan = try plan(inspection)
        var journal = HostWriteJournal(entries: inspection.journal?.entries.filter { plan.userFiles[HostPath($0.path)] == nil } ?? [])
        var userChanges: [HostFileChange] = []
        for path in feature.userFiles {
            guard let contents = plan.userFiles[path] else { continue }
            journal.entries.append(.installing(path: path.relative, original: inspection.original(of: path), contents: contents))
            userChanges.append(.write(path, contents, executable: plan.executableUserFiles.contains(path),
                                      expecting: try Self.expectation(for: inspection.read[path], at: path)))
        }
        let ownChanges = plan.ownFiles.keys.sorted().map { name in
            HostFileChange.write(feature.ownFile(name), plan.ownFiles[name]!.contents, executable: plan.ownFiles[name]!.executable, expecting: .anything)
        }
        // 不存在的上層資料夾(由淺到深)由安裝建立，記在紀錄裡;重複安裝時保留第一次建的。
        var created = inspection.journal?.createdDirectories ?? []
        var directoryChanges: [HostFileChange] = []
        if feature.createsParentDirectories {
            for directory in feature.parentDirectories {
                switch inspection.read[directory] {
                case .missing?, .missingDirectory?:
                    directoryChanges.append(.makeDirectory(directory))
                    if !created.contains(directory.relative) { created.append(directory.relative) }
                default:
                    continue
                }
            }
        }
        journal.createdDirectories = created.isEmpty ? nil : created
        // 先寫自己的檔案，使用者檔案最後寫：中途失敗時使用者檔案還沒動。
        let changes = [.write(feature.journalPath, try Self.encode(journal), expecting: .anything)] + ownChanges + directoryChanges + userChanges
        do {
            try await files.apply(changes)
        } catch let error as HostFilesError {
            // 分批送出時，前面的批次(安裝紀錄與自己的檔案)可能已經寫了、使用者檔案那批才被拒絕:
            // 沒有改到使用者檔案時把這次寫的紀錄與自己的檔案收掉，不留下「已安裝」的假象。
            // 只有一批時是整批 compare-and-swap，什麼都沒寫，不需要收。
            if inspection.journal == nil, (try? HostFiles.batches(of: changes).count) ?? 0 > 1 {
                switch error {
                case .changedSinceRead, .missingDirectory: try? await files.apply([.removeDirectory(feature.directory)])
                default: break
                }
            }
            throw error
        }
    }

    /// 還原。沒有安裝紀錄時什麼都不做。
    ///
    /// - Parameter merge: 使用者在安裝後又改過檔案時呼叫，拿到目前內容與安裝前內容，回傳撤掉功能修改後的內容。
    public func restore(merge: (HostPath, _ current: Data, _ original: Data?) throws -> Data) async throws {
        let inspection = try await inspect()
        guard let journal = inspection.journal else { return }
        var changes: [HostFileChange] = []
        for entry in journal.entries {
            let path = HostPath(entry.path)
            switch inspection.read[path] ?? .missing {
            case .file(let current, let version):
                let target = entry.matchesInstalled(current) ? entry.original : try merge(path, current, entry.original)
                if let target {
                    if target != current { changes.append(.write(path, target, expecting: .version(version))) }
                } else {
                    changes.append(.delete(path, expecting: .version(version)))
                }
            case .missing, .missingDirectory:
                // 安裝後使用者自己刪掉了：尊重使用者，不再建立。
                continue
            case .notRegularFile, .unreadable, .tooLarge:
                throw HostWriteError.unusableFile(path)
            }
        }
        // 自己建的資料夾由深到淺，空了才移除(使用者後來放了東西就保留)。
        let directories = (journal.createdDirectories ?? []).reversed().map { HostFileChange.removeEmptyDirectory(HostPath($0)) }
        try await files.apply(changes + directories + [.removeDirectory(feature.directory)])
    }

    static func expectation(for state: HostFileState?, at path: HostPath) throws -> HostFileExpectation {
        switch state ?? .missing {
        case .file(_, let version): .version(version)
        case .missing, .missingDirectory: .missing
        case .notRegularFile, .unreadable, .tooLarge: throw HostWriteError.unusableFile(path)
        }
    }

    static func encode(_ journal: HostWriteJournal) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(journal)
    }
}
