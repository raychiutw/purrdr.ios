import PurrdrCore
import PurrdrDesign
import SwiftUI

extension View {
    func pairedDevicesClearingSheet(_ model: PairedDevicesModel?) -> some View {
        sheet(isPresented: Binding(
            get: { model?.isChoosing == true },
            set: { if !$0 { model?.endChoosing() } }
        )) {
            if let model {
                PairedDevicesClearingSheet(model: model)
                    .interruptionTask()
            }
        }
    }
}

struct PairedDevicesClearingSheet: View {
    let model: PairedDevicesModel

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Clear Device Authorizations")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    SheetCloseToolbar(identifier: "pairedDevices.clearing.close") { model.endChoosing() }
                }
        }
        .appSheet(detents: [.large])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pairedDevices.clearing")
    }

    private var list: some View {
        List {
            Group {
                Section {
                    PairedDeviceFailures(model: model)
                    if case .failed(let error) = model.state {
                        ErrorLabel(error.text, area: "PairedDevicesClearingSheet", error: error.descriptor)
                    }
                    ForEach(model.devices) { device in
                        choice(device)
                    }
                } header: {
                    Text("Select the devices to clear")
                        .textCase(nil)
                        .sheetGlassText()
                } footer: {
                    if model.devices.contains(where: \.isCurrentDevice) {
                        Text("To remove this device, use “Remove Host” on the host page.")
                            .sheetGlassText()
                    }
                }
                Section {
                    Button(role: .destructive) {
                        model.requestRevocationOfSelection()
                    } label: {
                        Text("Clear Selected (\(model.selection.count))…")
                    }
                    .destructiveListAction()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .disabled(model.selection.isEmpty || model.isRevoking)
                    .accessibilityIdentifier("pairedDevices.clearing.confirm")
                    .confirmationDialog(
                        Text(PairedDeviceText.title(for: confirming)),
                        isPresented: Binding(
                            get: { model.confirmation?.origin == .selection },
                            set: { if !$0, model.confirmation?.origin == .selection { model.cancelRevocation() } }),
                        titleVisibility: .visible
                    ) {
                        Button("Clear Authorization", systemImage: "trash", role: .destructive) { model.acceptRevocation() }
                            .accessibilityIdentifier("pairedDevices.confirmRevoke")
                        Button("Cancel", role: .cancel) { model.cancelRevocation() }
                    } message: {
                        Text(PairedDeviceText.message(for: confirming))
                    }
                }
            }
            .listRow()
        }
        .appSheetList()
        .pullToReload { await model.load() }
    }

    private var confirming: [PairedDeviceRecord] { model.confirmation?.devices ?? [] }

    private func choice(_ device: PairedDeviceRecord) -> some View {
        let isSelected = model.selection.contains(device.id)
        return Button {
            model.toggle(device)
        } label: {
            HStack(spacing: 12) {
                PairedDeviceSummary(device: device)
                if model.revokingIDs.contains(device.id) {
                    ProgressView()
                } else if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.palette(.accentText))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .listAction()
        .disabled(!model.canRevoke(device))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(device.isCurrentDevice ? Text(verbatim: "") : Text(isSelected ? "Selected" : "Not Selected"))
        .accessibilityIdentifier("pairedDevices.choice.\(device.id)")
    }
}
