import SwiftUI

/// Turns on LocalDevVPN, or says where to get it.
struct LoopbackVPNButton: View {
    var onReturn: @MainActor () async -> Void = {}
    @Environment(\.openURL) private var openURL
    @State private var isMissing = false
    @State private var isWorking = false

    var body: some View {
        Button("Turn on LocalDevVPN", systemImage: "network") {
            isWorking = true
            Task {
                if await LoopbackVPN.turnOn() { await onReturn() } else { isMissing = true }
                isWorking = false
            }
        }
        .disabled(isWorking)
        .alert("LocalDevVPN isn't installed", isPresented: $isMissing) {
            Button("App Store") { openURL(LoopbackVPN.appStore) }
            Button("Project page") { openURL(LoopbackVPN.projectPage) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("""
            Apple removed it from the App Store in December 2026. If you had it before, you can still get it \
            there. A pairing file made over USB works without it: see Settings › Devices › Install without Wi-Fi.
            """)
        }
    }
}
