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
            Text("It's free. If your App Store doesn't have it, its project page lists other ways to get it.")
        }
    }
}
