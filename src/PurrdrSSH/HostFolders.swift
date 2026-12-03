import Foundation
import PurrdrCore

/// 一台主機有沒有 `gzip`:上傳收到 exit 69 後記住，之後這台主機的上傳直接用 identity。
///
/// 由呼叫端依主機保存(`HostsModel` 的每台主機一份，主機設定改了就重建、重新試)。
public actor HostGzipAvailability {
    public private(set) var isUnavailable = false

    public init() {}

    func markUnavailable() {
        isUnavailable = true
    }
}

/// 上傳檔案到主機的資料夾(行為規格 F13)。沒有 SFTP:上傳的 bytes 走 exec 的 stdin(ADR-0003);清單經主機服務(`HostFolderListing`)。
///
/// 指令是 POSIX(macOS、Linux);Windows 主機由 `WindowsHostChannel` 換成同樣輸出格式的 PowerShell(`WindowsScripts`)。
public struct HostFolders: Sendable {
    /// 每檔上限 25 MB(十進位,與 iOS 顯示的檔案大小一致)。
    public static let maximumUploadSize = 25_000_000

    let channel: any HostChannel
    let deflate: (any RawDeflate)?
    let gzipAvailability: HostGzipAvailability
    let sleep: Sleep

    /// - Parameters:
    ///   - deflate: 有的話，一般檔案壓得小時以 gzip 傳輸(`UploadTransfer.prepare`)。
    ///   - gzipAvailability: 這台主機有沒有 `gzip`;同一台主機的 `HostFolders` 共用一份。
    public init(
        channel: any HostChannel, deflate: (any RawDeflate)? = nil, gzipAvailability: HostGzipAvailability = HostGzipAvailability(),
        sleep: @escaping Sleep = Sleeping.task
    ) {
        self.channel = channel
        self.deflate = deflate
        self.gzipAvailability = gzipAvailability
        self.sleep = sleep
    }

    /// 上傳到 `folder`(絕對路徑),回傳主機上的絕對路徑。
    ///
    /// 大小(原始大小)與檔名在送出任何指令之前檢查;主機上已有同名項目時拒絕(永不覆寫)。
    /// 壓得小的一般檔案以 gzip 傳輸;主機沒有 `gzip` 時改用 identity 重傳一次，並記住(`HostGzipAvailability`)。
    public func upload(_ data: Data, named name: String, to folder: String) async throws -> String {
        guard data.count <= Self.maximumUploadSize else { throw HostFolderError.tooLarge }
        guard Self.isValidName(name) else { throw HostFolderError.invalidName }
        guard HostPathSyntax.isAbsolute(folder) else { throw HostFolderError.cannotOpen(folder) }
        let usableDeflate = await gzipAvailability.isUnavailable ? nil : deflate
        let transfer = UploadTransfer.prepare(data, named: name, deflate: usableDeflate)
        var result = try await send(transfer, originalSize: data.count, named: name, to: folder)
        if transfer.encoding == .gzip, result.exitCode == HostFolderCommand.ExitCode.gzipUnavailable {
            await gzipAvailability.markUnavailable()
            result = try await send(UploadTransfer(encoding: .identity, payload: data), originalSize: data.count, named: name, to: folder)
        }
        switch result.exitCode {
        case 0: break
        case HostFolderCommand.ExitCode.invalidName: throw HostFolderError.invalidName
        case HostFolderCommand.ExitCode.cannotOpen: throw HostFolderError.cannotOpen(result.stderrText)
        case HostFolderCommand.ExitCode.alreadyExists: throw HostFolderError.alreadyExists
        case HostFolderCommand.ExitCode.sizeMismatch: throw HostFolderError.interrupted
        default: throw HostFolderError.failed(exitCode: result.exitCode, message: result.stderrText)
        }
        let path = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard HostPathSyntax.isAbsolute(path, endingWith: name) else {
            throw HostFolderError.unexpectedPath(path)
        }
        return path
    }

    /// 執行一次上傳指令、寫入傳輸 bytes,在期限內(`HostCommandDeadline.upload`)讀到結束狀態。
    private func send(_ transfer: UploadTransfer, originalSize: Int, named name: String, to folder: String) async throws -> CommandResult {
        let payload = transfer.payload
        let upload = FolderUpload(
            folder: folder, name: name, originalSize: originalSize, encoding: transfer.encoding, transferSize: payload.count)
        do {
            return try await channel.runOnce(
                HostFolderCommand.upload(upload), deadline: HostCommandDeadline.upload(bytes: payload.count), sleep: sleep
            ) { session in
                try await self.run(session, input: payload)
            }
        } catch HostCommandError.deadlineExceeded {
            throw HostFolderError.deadlineExceeded
        } catch let error as CancellationError {
            throw error
        } catch let error as HostFolderError {
            throw error
        } catch {
            throw HostFolderError.interrupted
        }
    }

    /// 檔名不可為空、`.`、`..`,不可含 `/`、NUL;也不可含換行(主機回傳的路徑以換行結尾)。
    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains { $0 == "/" || $0 == "\u{0}" || $0.isNewline }
    }

    /// stdin 每次寫入的大小(中斷時能盡早發現)。
    static let chunkSize = 64 * 1024

    /// 寫 bytes(有的話)、送 EOF、讀到結束狀態。連線層失敗、被訊號結束、沒有結束狀態就斷了，都是 `interrupted`;
    /// 逾時(`HostCommandError`)與取消照原樣丟出。
    private func run(_ session: any ExecSession, input: Data?) async throws -> CommandResult {
        do {
            if let input {
                var offset = input.startIndex
                while offset < input.endIndex {
                    let end = input.index(offset, offsetBy: Self.chunkSize, limitedBy: input.endIndex) ?? input.endIndex
                    do {
                        try await session.write(input[offset..<end])
                    } catch {
                        // 腳本可能已提早結束(資料夾打不開、檔名不行):不再寫，改讀它的結束狀態。
                        break
                    }
                    offset = end
                }
            }
            await session.closeStdin()
            let result = try await session.read()
            guard result.didExit, result.signal == nil else { throw HostFolderError.interrupted }
            return result
        } catch let error as CancellationError {
            throw error
        } catch let error as HostFolderError {
            throw error
        } catch let error as HostCommandError {
            throw error
        } catch {
            throw HostFolderError.interrupted
        }
    }
}

/// 一次檔案上傳在指令上的參數。
public struct FolderUpload: Sendable, Equatable {
    /// 目的資料夾(絕對路徑)。
    public var folder: String
    public var name: String
    /// 原始大小：主機最後寫入的檔案大小。
    public var originalSize: Int
    public var encoding: UploadTransferEncoding
    /// stdin 上的 bytes 數(identity 時同原始大小)。
    public var transferSize: Int

    public init(folder: String, name: String, originalSize: Int, encoding: UploadTransferEncoding, transferSize: Int) {
        self.folder = folder
        self.name = name
        self.originalSize = originalSize
        self.encoding = encoding
        self.transferSize = transferSize
    }
}

/// 上傳的主機指令(POSIX sh)。清單改走主機服務的 `directory.list`(#783)。
///
/// - 指令是 `/bin/sh -c '<腳本>' <名稱> '<參數>'…`:不依賴使用者的登入 shell(可能是 fish)。腳本不含反斜線
///   (fish 在單引號內仍處理 `\`)、不明確 `exit 0`(行為規格 §3.2)。
/// - 上傳:bytes 走 stdin,寫到目的資料夾的隱藏暫存檔;收到的大小不同(中斷)就刪掉、失敗結束。
///   gzip 傳輸先檢查收到的傳輸大小，再以 `gzip -dc` 解壓並檢查原始大小;
///   同名項目已存在則拒絕。以 `ln` 建立正式檔(已存在時失敗，不會有「檢查後被別人建立」的覆寫)。
///   `umask 077`:新檔只有本人可讀。
public enum HostFolderCommand {
    enum ExitCode {
        static let invalidName: Int32 = 64
        static let cannotOpen: Int32 = 66
        /// 主機沒有 `gzip`(gzip 傳輸時):呼叫端改用 identity。
        static let gzipUnavailable: Int32 = 69
        static let alreadyExists: Int32 = 73
        static let sizeMismatch: Int32 = 75
    }

    static let prelude = """
        PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
        LC_ALL=C
        export PATH LC_ALL

        """

    /// 逾時時 TERM 由這裡的 trap 處理：刪暫存檔、exit 70。
    static let uploadScript = HostScriptTimeLimit.posixUpload(prelude + """
        umask 077
        nl='
        '
        dir=$1
        name=$2
        size=$3
        encoding=$4
        transfer=$5
        case $name in
          '' | . | .. | */*) exit 64 ;;
        esac
        cd "$dir" || exit 66
        if [ "$encoding" = gzip ] && ! command -v gzip > /dev/null 2>&1; then exit 69; fi
        tmp=$(mktemp ./.purrdr-upload.XXXXXX) || exit 71
        raw=$tmp
        trap 'rm -f "$tmp" "$raw"' EXIT
        trap 'rm -f "$tmp" "$raw"; exit 70' HUP INT TERM PIPE
        if [ "$encoding" = gzip ]; then raw=$(mktemp ./.purrdr-upload.XXXXXX) || exit 71; fi
        cat > "$raw" || exit 72
        got=$(($(wc -c < "$raw")))
        if [ "$got" != "$transfer" ]; then exit 75; fi
        if [ "$raw" != "$tmp" ]; then gzip -dc < "$raw" > "$tmp" 2> /dev/null || exit 75; fi
        got=$(($(wc -c < "$tmp")))
        if [ "$got" != "$size" ]; then exit 75; fi
        if [ -e "./$name" ] || [ -L "./$name" ]; then exit 73; fi
        if ! ln "$tmp" "./$name" 2> /dev/null; then
          if [ -e "./$name" ] || [ -L "./$name" ]; then exit 73; fi
          exit 71
        fi
        d=$(pwd)
        if [ "$d" = / ]; then d=; fi
        printf '%s/%s%s' "$d" "$name" "$nl"
        """, transferSizeParameter: 5)

    public static func upload(_ upload: FolderUpload) -> String {
        command(uploadScript, name: "purrdr-put", arguments: [
            upload.folder, upload.name, String(upload.originalSize), upload.encoding.rawValue, String(upload.transferSize),
        ])
    }

    /// - Parameters:
    ///   - size: 原始大小(主機寫入的檔案大小)。
    ///   - transferSize: stdin 上的 bytes 數;`nil` 時同 `size`。
    public static func upload(
        folder: String, name: String, size: Int, encoding: UploadTransferEncoding = .identity, transferSize: Int? = nil
    ) -> String {
        upload(FolderUpload(folder: folder, name: name, originalSize: size, encoding: encoding, transferSize: transferSize ?? size))
    }

    private static func command(_ script: String, name: String, arguments: [String]) -> String {
        (["/bin/sh", "-c", PosixShell.quote(script), name] + arguments.map(PosixShell.quote)).joined(separator: " ")
    }

    /// Demo 主機與 Windows 通道用：認得上傳指令就回傳它的參數。
    public static func parseUpload(_ command: String) -> FolderUpload? {
        guard let arguments = arguments(of: command, script: uploadScript, name: "purrdr-put"), arguments.count == 5,
              let originalSize = Int(arguments[2]), let encoding = UploadTransferEncoding(rawValue: arguments[3]),
              let transferSize = Int(arguments[4]) else { return nil }
        return FolderUpload(
            folder: arguments[0], name: arguments[1], originalSize: originalSize, encoding: encoding, transferSize: transferSize)
    }

    private static func arguments(of command: String, script: String, name: String) -> [String]? {
        let prefix = ["/bin/sh", "-c", PosixShell.quote(script), name].joined(separator: " ") + " "
        guard command.hasPrefix(prefix) else { return nil }
        return PosixShell.unquote(String(command.dropFirst(prefix.count)))
    }
}
