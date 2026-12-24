import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AccountController.self) private var account
    @Environment(DeviceController.self) private var devices
    @Environment(SDKController.self) private var sdk
    @Environment(RefreshController.self) private var refresh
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
                            Label("GitHub", plain: .markGithub)
                        }
                    }
                    NavigationLink {
                        AppleAccountView()
                    } label: {
                        LabeledContent {
                            Text(signerName)
                        } label: {
                            Label("Signing accounts", plain: .key)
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
                            Label("Devices", plain: .deviceMobile)
                        }
                    }
                    NavigationLink {
                        InstalledAppsView()
                    } label: {
                        LabeledContent {
                            Text(nextToExpire)
                        } label: {
                            Label("Installed apps", plain: .package)
                        }
                    }
                }

                Section("Build") {
                    if let activity = sdk.activity {
                        SDKProgress(activity: activity)
                    } else {
                        NavigationLink {
                            SDKView()
                        } label: {
                            LabeledContent {
                                Text(sdkStatus)
                            } label: {
                                Label { Text("SDK") } icon: { XcodeIcon() }
                            }
                        }
                        if let error = sdk.error {
                            Label(verbatim: error, octicon: .alert).font(.footnote)
                        }
                    }
                    NavigationLink {
                        SigningView()
                    } label: {
                        LabeledContent {
                            Text(account.account?.team?.name ?? "")
                        } label: {
                            Label("Signing and profiles", plain: .shieldLock)
                        }
                    }
                    Button {
                        URLCache.shared.removeAllCachedResponses()
                        cacheCleared = true
                    } label: {
                        LabeledContent {
                            Text(cacheCleared ? String(localized: "Cleared") : (URLCache.shared.currentDiskUsage).byteCount)
                        } label: {
                            Label("Clear downloaded data", plain: .trash)
                        }
                    }
                    .foregroundStyle(Color.primary)
                }

                Section("App") {
                    NavigationLink {
                        UpdateView()
                    } label: {
                        Label("Update", plain: .download)
                    }
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Look", plain: .paintbrush)
                    }
                    Link(destination: URL(string: "https://github.com/xtool-org/xtool")!) {
                        Label("xtool on GitHub", plain: .markGithub)
                    }
                    .foregroundStyle(Color.primary)
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }

    private var accountName: String {
        if let login = model.user?.login { return login }
        return model.isSignedIn ? String(localized: "Signed in") : String(localized: "Not signed in")
    }

    private var signerName: String {
        switch account.signer {
        case .account(let account): account.appleID
        case .certificate(let certificate): certificate.name
        case nil: String(localized: "Not signed in")
        }
    }

    /// "in 3 days"
    private var nextToExpire: String {
        guard let date = refresh.apps(on: devices.selectedUDID).map(\.expiresAt).min() else { return "" }
        return date < .now ? String(localized: "Expired") : date.relative
    }

    private var sdkStatus: String {
        sdk.installed.isEmpty ? String(localized: "None") : sdk.installed.map(\.name).joined(separator: ", ")
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
