import SwiftUI

/// Settings › Devices › Install without Wi-Fi: the two ways to install on this iPhone over mobile data.
struct MobileDataView: View {
    @Environment(\.openURL) private var openURL
    @State private var isReady = MobileData.isShortcutReady
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Label("Turn on Personal Hotspot in iOS Settings", systemImage: "personalhotspot")
                Label("Install as usual, with mobile data on", systemImage: "square.and.arrow.down")
            } header: {
                Text("With Personal Hotspot")
            } footer: {
                Text("""
                Needs no VPN, but a pairing file for this iPhone made once over USB. Add it in \
                Settings › Devices, even if this iPhone is already paired without a cable. Nobody has to \
                join the hotspot. With that file, xtool also works without a VPN on Wi-Fi.
                """)
            }

            Section {
                Text("""
                iOS lets xtool connect through LocalDevVPN while mobile data is off, and keeps the connection \
                when it's back on. xtool tells you when to turn it off and on in Control Center.
                """)
                .font(.footnote)
            } header: {
                Text("With LocalDevVPN")
            }

            Section {
                Button("Add the shortcut", systemImage: "plus") {
                    if let url = MobileData.addShortcut { openURL(url) }
                }
                Button("Check it", systemImage: "checkmark.circle", action: check).disabled(isChecking)
                if isReady {
                    Label("xtool uses this shortcut", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Stop using it", role: .destructive) {
                        MobileData.isShortcutReady = false
                        isReady = false
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } header: {
                Text("Switch mobile data automatically")
            } footer: {
                Text("""
                Optional. The shortcut “\(MobileData.shortcutName)” turns mobile data off and on for xtool, so \
                you don't have to. Keep its name. Checking it doesn't change anything.
                """)
            }
        }
        .navigationTitle("Install without Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func check() {
        isChecking = true
        error = nil
        Task {
            do {
                try await MobileData.checkShortcut()
            } catch {
                self.error = error.userMessage
            }
            isReady = MobileData.isShortcutReady
            isChecking = false
        }
    }
}
