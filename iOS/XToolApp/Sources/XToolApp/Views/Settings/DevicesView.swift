import SwiftUI
import UniformTypeIdentifiers

/// Settings › Devices: the iPhones this app can install on and read logs from.
struct DevicesView: View {
    @Environment(DeviceController.self) private var controller
    @State private var isImporting = false
    @State private var isPairing = false

    var body: some View {
        List {
            if !controller.isAvailable {
                Section { Text(SigningUnavailable.message).font(.footnote) }
            }

            if !controller.paired.isEmpty {
                Section {
                    ForEach(controller.paired) { device in
                        NavigationLink {
                            DeviceView(udid: device.udid)
                        } label: {
                            DeviceRow(device: device)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { controller.forget(device.udid) }
                        }
                    }
                } footer: {
                    Text("Devices must be unlocked and on the same Wi-Fi as this iPhone.")
                }

                Section {
                    NavigationLink("Install without Wi-Fi") { MobileDataView() }
                } footer: {
                    Text("How to install on this iPhone over mobile data.")
                }
            }

            if let step = controller.step {
                Section { ConnectionStepLabel(step: step) }
            }

            if let error = controller.error {
                Section {
                    Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                }
            }

            Section {
                Button("Pair without a cable", octicon: .broadcast) { isPairing = true }
                    .disabled(!controller.isAvailable)
            } header: {
                Text("Add a device")
            } footer: {
                Text("For devices with iOS 27 or later, including this one.")
            }

            Section {
                Button("Add a pairing file", octicon: .plus) { isImporting = true }
                    .disabled(!controller.isAvailable)
            } footer: {
                Text("""
                Devices with iOS 26 or earlier are paired once over USB: run “xtool wifi pair -o iphone.plist” on Android, \
                Linux or a Mac with the device plugged in, send that file to this iPhone and pick it here. \
                Pairing files from other tools work too. Keep the file private: it gives the same access \
                as a trusted computer.
                """)
            }
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if controller.isSearching {
                ProgressView()
            } else {
                Button("Look again", octicon: .sync) { Task { await controller.search() } }
                    .disabled(controller.paired.isEmpty)
            }
        }
        .refreshable { await controller.search() }
        .task { if !controller.hasSearched { await controller.search() } }
        .sheet(isPresented: $isPairing) { PairingView() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.pairingTypes) { result in
            switch result {
            case .success(let url):
                controller.importPairing(from: url)
                Task { await controller.search() }
            case .failure(let error):
                controller.error = error.userMessage
            }
        }
    }

    /// Pairing files are property lists, but tools name them .plist, .mobiledevicepairing, …
    private static let pairingTypes: [UTType] = [
        .propertyList, .xmlPropertyList, .binaryPropertyList, .data,
        UTType(filenameExtension: "mobiledevicepairing"),
        UTType(filenameExtension: "mobiledevicepair"),
    ].compactMap { $0 }
}

struct DeviceRow: View {
    @Environment(DeviceController.self) private var controller
    var device: PairedDevice

    var body: some View {
        HStack(spacing: 12) {
            Image(octicon: .deviceMobile, size: 24).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.name(of: device.udid))
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if controller.found[device.udid] != nil {
                Circle()
                    .fill(controller.found[device.udid]?.problem == nil ? Primer.success : Primer.attention)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
        }
    }

    private var status: String {
        if let found = controller.found[device.udid] {
            if let problem = found.problem { return problem }
            return device.isThisDevice || found.isDirect
                ? String(localized: "This iPhone")
                : String(localized: "On the network at \(found.address)")
        }
        if controller.isSearching { return String(localized: "Looking…") }
        return controller.hasSearched
            ? String(localized: "Not found on the network")
            : device.lastAddress.map { String(localized: "Last seen at \($0)") } ?? device.udid
    }
}

private struct DeviceView: View {
    @Environment(DeviceController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    var udid: String
    @State private var address = ""

    private var pairings: Set<PairedDevice.Pairing> {
        controller.paired.first { $0.udid == udid }?.pairings ?? []
    }
    private var isThisDevice: Bool { controller.paired.contains { $0.udid == udid && $0.isThisDevice } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: controller.name(of: udid))
                LabeledContent("UDID") {
                    Text(udid).font(.caption.monospaced()).textSelection(.enabled)
                }
                if let found = controller.found[udid] {
                    LabeledContent("Address", value: found.address)
                    LabeledContent("Found by", value: found.method)
                    if let problem = found.problem {
                        Label(verbatim: problem, octicon: .alert).foregroundStyle(Primer.attention)
                    }
                    if found.needsVPN {
                        LoopbackVPNButton { await controller.search() }
                    }
                    if let step = controller.step {
                        ConnectionStepLabel(step: step)
                    } else if found.needsMobileDataOff {
                        Button("Connect over mobile data") { Task { await controller.connect(to: udid) } }
                    }
                }
                if pairings.contains(.usb), let status = controller.directStatus {
                    LabeledContent("Without a VPN", value: status)
                }
            }
            Section {
                PairingRow(
                    title: "Without a cable", detail: "Needed for the debugger",
                    isThere: pairings.contains(.wireless)
                ) {
                    controller.forget(udid, [.wireless])
                }
                PairingRow(
                    title: "Over USB", detail: "Lets this iPhone reach itself without a VPN",
                    isThere: pairings.contains(.usb)
                ) {
                    controller.forget(udid, [.usb])
                }
            } header: {
                Text("Pairings")
            } footer: {
                Text("""
                A device can have both, and xtool uses the one that works. Adding one keeps the other. Add the \
                missing one in Settings › Devices.
                """)
            }
            Section {
                TextField("192.168.0.75", text: $address)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                Button("Use this address") {
                    controller.setAddress(address, for: udid)
                    Task { await controller.search() }
                }
                .disabled(address.isEmpty || controller.isSearching)
            } header: {
                Text("Can't find it?")
            } footer: {
                Text(isThisDevice
                    ? "The address LocalDevVPN gives this iPhone, usually 10.7.0.1."
                    : "The device shows its address in iOS Settings › Wi-Fi › ⓘ › IP Address.")
            }
            Section {
                Button("Forget this device", role: .destructive) {
                    controller.forget(udid)
                    dismiss()
                }
            }
        }
        .navigationTitle(controller.name(of: udid))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Whether a device has one kind of pairing, with a way to remove just that one
private struct PairingRow: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    var isThere: Bool
    var remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(octicon: isThere ? .checkCircleFill : .dash, size: 18)
                .foregroundStyle(isThere ? Color.primary : Color.secondary)
                .accessibilityLabel(isThere ? "Paired" : "Not paired")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions {
            if isThere { Button("Remove", role: .destructive, action: remove) }
        }
    }
}
