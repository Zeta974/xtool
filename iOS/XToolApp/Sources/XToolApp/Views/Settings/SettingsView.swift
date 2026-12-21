import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AccountController.self) private var account
    @Environment(DeviceController.self) private var devices
    @AppStorage("appearance") private var appearance: Appearance = .system
    @State private var cacheCleared = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Accounts") {
                    NavigationLink {
                        GitHubSettingsView()
                    } label: {
                        LabeledContent {
                            Text(accountName)
                        } label: {
                            Label("GitHub", systemImage: "person.crop.square")
                        }
                    }
                    NavigationLink {
                        AppleAccountView()
                    } label: {
                        LabeledContent {
                            Text(account.account?.appleID ?? String(localized: "Not signed in"))
                        } label: {
                            Label("Apple ID for signing", systemImage: "person.badge.key")
                        }
                    }
                }

                Section("Devices") {
                    NavigationLink {
                        DevicesView()
                    } label: {
                        LabeledContent {
                            Text(devices.paired.isEmpty ? "" : "\(devices.paired.count)")
                        } label: {
                            Label("Devices", systemImage: "iphone")
                        }
                    }
                    later("Same-iPhone install", systemImage: "arrow.down.app")
                }

                Section("Build") {
                    later("SDKs and toolchains", systemImage: "shippingbox")
                    NavigationLink {
                        SigningView()
                    } label: {
                        LabeledContent {
                            Text(account.account?.team?.name ?? "")
                        } label: {
                            Label("Signing and profiles", systemImage: "lock")
                        }
                    }
                    Button {
                        URLCache.shared.removeAllCachedResponses()
                        cacheCleared = true
                    } label: {
                        LabeledContent {
                            Text(cacheCleared ? String(localized: "Cleared") : (URLCache.shared.currentDiskUsage).byteCount)
                        } label: {
                            Label("Clear downloaded data", systemImage: "internaldrive")
                        }
                    }
                }

                Section("App") {
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Look", systemImage: "circle.lefthalf.filled")
                    }
                    Link(destination: URL(string: "https://github.com/xtool-org/xtool")!) {
                        Label("xtool on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private var accountName: String {
        if let login = model.user?.login { return login }
        return model.isSignedIn ? String(localized: "Signed in") : String(localized: "Not signed in")
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// A row for something the app will do in a later version.
    private func later(_ title: LocalizedStringKey, systemImage: String) -> some View {
        LabeledContent {
            Text("Later")
        } label: {
            Label(title, systemImage: systemImage)
        }
        .foregroundStyle(.secondary)
    }
}
