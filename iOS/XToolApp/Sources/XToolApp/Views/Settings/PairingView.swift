import SwiftUI

/// Pairs a device without a cable: it finds xtool in its own Developer Mode settings.
struct PairingView: View {
    @Environment(DeviceController.self) private var devices
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pairing = PairingController()

    var body: some View {
        NavigationStack {
            Form {
                Section { status }
                if pairing.isWaiting {
                    Section {
                        step(1, "Open Settings › Privacy & Security › Developer Mode on the device.")
                        step(2, "Tap “\(DevicePairingEvent.hostName)” in the list of computers.")
                        step(3, "If iOS asks for the device's own passcode, type that first.")
                        step(4, "Then type the 6-digit code that xtool shows.")
                    } header: {
                        Text("On the device to pair")
                    } footer: {
                        Text("It needs iOS 27 and the same Wi-Fi as this iPhone.")
                    }
                    Section {
                        Button("Open Settings", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    } header: {
                        Text("To pair this iPhone with itself")
                    } footer: {
                        Text("""
                        Do the same here. The code arrives as a notification. iOS only lets xtool wait about \
                        30 seconds in the background, so open the Developer Mode page before you start. \
                        Installing on this iPhone also needs the free app LocalDevVPN.
                        """)
                    }
                }
            }
            .navigationTitle("Pair a device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(pairing.isWaiting ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
        .onAppear(perform: start)
        .onDisappear { pairing.stop() }
    }

    @ViewBuilder
    private var status: some View {
        switch pairing.phase {
        case .starting:
            working("Starting…")
        case .waiting(let name):
            working("Waiting for a device to pick “\(name)”…")
            if let hint = pairing.hint {
                Label(hint, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        case .code(let code):
            VStack(spacing: 6) {
                Text(code)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                Text("Type this code on the device.").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        case .paired(let device):
            Label("Paired with \(device.name ?? device.udid)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if device.isThisDevice {
                Text("Turn on LocalDevVPN whenever you install on this iPhone or read its logs.")
                    .font(.footnote)
                localDevVPN
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Button("Start again", systemImage: "arrow.clockwise", action: start)
        }
    }

    private var localDevVPN: some View {
        Link(destination: .localDevVPN) {
            Label("LocalDevVPN in the App Store", systemImage: "arrow.up.right.square")
        }
    }

    private func working(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text)
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill").foregroundStyle(.tint)
        }
    }

    private func start() {
        pairing.start { device in
            devices.didPair(device)
            Task { await devices.search() }
        }
    }
}

extension URL {
    /// A VPN that goes nowhere: it lets an iPhone connect to its own services.
    static let localDevVPN = URL(string: "https://apps.apple.com/app/id6755608044")!
}
