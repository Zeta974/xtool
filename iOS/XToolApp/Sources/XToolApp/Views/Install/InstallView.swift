import SwiftUI
import UniformTypeIdentifiers

/// Signs an .ipa and installs it on a paired device.
struct InstallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(InstallController.self) private var install
    @Environment(AccountController.self) private var account
    @Environment(DeviceController.self) private var devices
    @State private var isPickingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section("App") {
                    if let info = install.info {
                        AppInfoRows(info: info)
                    } else if install.source != nil {
                        Label(verbatim: install.appName, octicon: .package)
                    }
                    Button(install.source == nil ? "Choose an .ipa file" : "Choose another file") {
                        isPickingFile = true
                    }
                    .disabled(install.isWorking)
                }

                deviceSection
                accountSection
                accessSection
                progressSection
            }
            .navigationTitle("Install an app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { actionButton }
        }
        .task(id: install.source) { await install.loadInfo() }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: Self.types) { result in
            if case .success(let url) = result { install.open(url) }
        }
        .revocationAlert(for: install, isActive: install.isPresented)
        .interactiveDismissDisabled(install.isWorking)
    }

    private static let types: [UTType] = [
        UTType("com.apple.itunes.ipa"), UTType(filenameExtension: "ipa"),
    ].compactMap { $0 }

    @ViewBuilder
    private var deviceSection: some View {
        @Bindable var devices = devices
        Section("Device") {
            if devices.paired.isEmpty {
                NavigationLink("Add a device") { DevicesView() }
            } else {
                Picker("Install on", selection: $devices.selectedUDID) {
                    ForEach(devices.paired) { device in
                        Text(devices.name(of: device.udid)).tag(Optional(device.udid))
                    }
                }
                .disabled(install.isWorking)
            }
        }
    }

    private var accountSection: some View {
        Section {
            if account.accounts.count + account.certificates.count > 1 {
                AccountPicker(title: "Sign with").disabled(install.isWorking)
            }
            NavigationLink {
                AppleAccountView()
            } label: {
                switch account.signer {
                case .account(let account): LabeledContent("Team", value: account.team?.name ?? "")
                case .certificate(let certificate): LabeledContent("Certificate", value: certificate.name)
                case nil: LabeledContent("Signed by", value: String(localized: "Not signed in"))
                }
            }
            .disabled(install.isWorking)
        } header: {
            Text("Signing")
        } footer: {
            if case .account(let account) = account.signer, account.team?.isFree == true {
                Text("With a free team the app works for 7 days; xtool refreshes it by itself: see Settings › Installed apps.")
            }
        }
    }

    private var accessSection: some View {
        @Bindable var install = install
        return Section {
            Toggle("Give it the pairing file", isOn: $install.givesAccess).disabled(install.isWorking)
        } footer: {
            Text("""
            For SideStore, StikDebug, Feather and other apps that ask for one. It lets the app control the \
            device, so only use it with apps you trust. The xtool app also gets your certificate.
            """)
        }
    }

    @ViewBuilder
    private var progressSection: some View {
        switch install.phase {
        case .ready:
            EmptyView()
        case .working(let stage, let progress):
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if let progress {
                        ProgressView(value: min(max(progress, 0), 1))
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    Text(stage).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if let step = devices.step {
                    ConnectionStepLabel(step: step)
                }
                if let hint = install.hint {
                    Label(verbatim: hint, octicon: .info)
                }
            } footer: {
                Text(install.replacesThisApp
                    ? "xtool replaces itself and goes to the Home Screen for that. Open it again after the message."
                    : "Keep xtool open and the device unlocked.")
            }
        case .installed(let bundleID):
            Section {
                Label("Installed", octicon: .checkCircleFill).foregroundStyle(Primer.success)
                LabeledContent("Bundle ID", value: bundleID)
                if !install.leftOut.isEmpty {
                    Label(
                        "Signed without these, which the profiles don't have: \(install.leftOut.joined(separator: ", "))",
                        octicon: .alert
                    )
                    .font(.footnote)
                }
                if let warning = install.warning {
                    Label(verbatim: warning, octicon: .alert).font(.footnote)
                }
            } footer: {
                Text("""
                The first time, trust the developer on that device in Settings › General › VPN & Device \
                Management, and turn on Developer Mode in Settings › Privacy & Security.
                """)
            }
        case .failed(let message):
            Section {
                Label(verbatim: message, octicon: .alert)
                    .foregroundStyle(Primer.attention)
                    .textSelection(.enabled)
            }
        }
    }

    private var actionButton: some View {
        Group {
            if install.isWorking {
                Button(role: .destructive) {
                    install.stop()
                } label: {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    if let signer = account.signer { install.start(signer: signer, devices: devices) }
                } label: {
                    Text("Sign and install").frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .primaryButton()
                .disabled(install.source == nil || account.signer?.isReady != true || devices.selected == nil)
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

/// The app's icon and name, and what matters before installing it.
private struct AppInfoRows: View {
    var info: AppInfo

    var body: some View {
        HStack(spacing: 14) {
            icon
                .frame(width: 60, height: 60)
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: info.name).font(.headline)
                Text(verbatim: info.bundleID)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
        if let version = info.versionText { LabeledContent("Version", value: version) }
        LabeledContent("Size", value: Int64(info.size).formatted(.byteCount(style: .file)))
        if let minimum = info.minimumOS { LabeledContent("Needs", value: String(localized: "iOS \(minimum) or later")) }
        if !info.extensions.isEmpty {
            LabeledContent("Extensions", value: info.extensions.count.formatted())
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let image = info.icon.flatMap(UIImage.init(data:)) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Image(octicon: .package, size: 28)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.tertiarySystemFill))
        }
    }
}

extension View {
    /// Asks before a free team's other certificates are revoked.
    func revocationAlert(for install: InstallController, isActive: Bool) -> some View {
        // The buttons answer; the alert itself only follows the controller.
        let isAsking = Binding { isActive && !install.certificatesToRevoke.isEmpty } set: { _ in }
        return alert("Revoke certificates?", isPresented: isAsking) {
            Button("Revoke", role: .destructive) { install.answerRevocation(true) }
            Button("Cancel", role: .cancel) { install.answerRevocation(false) }
        } message: {
            Text("""
            A free team can only have a certificate made by one tool at a time. Going on revokes these, \
            and apps signed with them stop opening:
            \(install.certificatesToRevoke.map(\.name).joined(separator: "\n"))

            If xtool on another device made it, cancel and share it instead: see Settings › Signing.
            """)
        }
    }
}
