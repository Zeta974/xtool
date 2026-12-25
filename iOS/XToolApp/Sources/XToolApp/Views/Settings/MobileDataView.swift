import SwiftUI

/// Settings › Devices › Install without Wi-Fi: the two ways to install on this iPhone over mobile data.
struct MobileDataView: View {
    @Environment(\.openURL) private var openURL
    @State private var name = MobileData.shortcutName
    @State private var isReady = MobileData.isShortcutReady
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Label("Turn on Personal Hotspot in iOS Settings", octicon: .broadcast)
                Label("Install as usual, with mobile data on", octicon: .download)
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
                Button("Get the shortcut", octicon: .download) {
                    if let url = MobileData.shortcutLink { openURL(url) }
                }
                TextField("Name of the shortcut", text: $name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .onChange(of: name) {
                        MobileData.shortcutName = name.trimmingCharacters(in: .whitespaces)
                        isReady = false
                    }
                Button("Check it", octicon: .checkCircle, action: check)
                    .disabled(isChecking || name.trimmingCharacters(in: .whitespaces).isEmpty)
                if isReady {
                    Label("xtool uses your shortcut", octicon: .checkCircleFill)
                    Button("Stop using it", role: .destructive) {
                        MobileData.isShortcutReady = false
                        isReady = false
                    }
                }
                if let error {
                    Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                }
            } header: {
                Text("Switch mobile data automatically")
            } footer: {
                Text("""
                Optional. Tap “Get the shortcut”, add it, then come back and check it. If you rename it, or use \
                your own with “Set Mobile Data” on Toggle, type its name here. xtool runs it twice, so you \
                don't have to open Control Center. Checking it turns mobile data off and back on.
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
