import SwiftUI

/// Settings › Devices › Install without Wi-Fi: the two ways to install on this iPhone over mobile data.
struct MobileDataView: View {
    @Environment(\.openURL) private var openURL
    @State private var isReady = MobileData.areShortcutsReady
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
                Text("1. Make a shortcut with the one action “Set Mobile Data”, set to Off. Call it “xtool data off”.")
                Text("2. Make another one that sets it to On. Call it “xtool data on”.")
                Button("Open Shortcuts", octicon: .linkExternal) {
                    if let url = MobileData.shortcutsApp { openURL(url) }
                }
                Button("Check them", octicon: .checkCircle, action: check).disabled(isChecking)
                if isReady {
                    Label("xtool uses your shortcuts", octicon: .checkCircleFill)
                    Button("Stop using them", role: .destructive) {
                        MobileData.areShortcutsReady = false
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
                Optional. xtool runs these two shortcuts, so you don't have to open Control Center. Checking \
                them turns mobile data off and back on.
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
                try await MobileData.checkShortcuts()
            } catch {
                self.error = error.userMessage
            }
            isReady = MobileData.areShortcutsReady
            isChecking = false
        }
    }
}
