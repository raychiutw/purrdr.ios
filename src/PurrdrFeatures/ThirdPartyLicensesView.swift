import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 設定「關於」的「第三方授權」頁(#802):清單與授權全文由 `ThirdPartyLicenseCatalog` 從 bundle 讀出,和 NOTICE 同一份來源。
struct ThirdPartyLicensesView: View {
    private let loaded: Result<[ThirdPartyLicenseEntry], ThirdPartyManifestError>
    /// 授權全文開在 sheet 裡(設定最多 3 層,#1272),不再往下推一層。
    @State private var presented: ThirdPartyLicenseEntry?

    init() {
        loaded = Self.loadFromBundle()
    }

    private static func loadFromBundle() -> Result<[ThirdPartyLicenseEntry], ThirdPartyManifestError> {
        let root = Bundle.module.resourceURL
        do {
            let entries = try ThirdPartyLicenseCatalog.load { path in
                root.flatMap { try? Data(contentsOf: $0.appending(path: path)) }
            }
            return .success(entries)
        } catch let error as ThirdPartyManifestError {
            return .failure(error)
        } catch {
            return .failure(.malformed)
        }
    }

    var body: some View {
        List {
            Group {
                switch loaded {
                case .success(let entries):
                    ForEach(entries) { entry in
                        Button {
                            presented = entry
                        } label: {
                            LabeledContent(entry.package.name, value: entry.package.license)
                        }
                        .listAction()
                        .accessibilityIdentifier("licenses.row.\(entry.package.id)")
                    }
                case .failure:
                    Text("Couldn’t Load Licenses")
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("licenses.error")
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Third-Party Licenses")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("licenses.list")
        .sheet(item: $presented) { entry in
            NavigationStack {
                ThirdPartyLicenseDetailView(entry: entry)
                    .toolbar { SheetCloseToolbar(identifier: "licenses.detail.done") }
            }
            .interruptionTask()
        }
    }
}

/// 一個套件的名稱、版本、授權、來源與授權全文。
private struct ThirdPartyLicenseDetailView: View {
    let entry: ThirdPartyLicenseEntry

    var body: some View {
        List {
            Group {
                Section {
                    LabeledContent("Version", value: entry.package.version)
                    LabeledContent("License", value: entry.package.license)
                    if let url = URL(string: entry.package.sourceURL) {
                        Link("Source", destination: url)
                            .foregroundStyle(.palette(.accentText))
                    }
                }
                Section {
                    Text(entry.text)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("licenses.text.\(entry.package.id)")
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle(entry.package.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
