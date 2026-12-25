import SwiftUI

/// Settings › Installed apps: when the apps on a device stop opening, and a way to put that off.
struct InstalledAppsView: View {
    @Environment(RefreshController.self) private var controller
    @Environment(DeviceController.self) private var devices
    @Environment(AccountController.self) private var account

    private var apps: [InstalledApp] { controller.apps(on: devices.selectedUDID) }

    var body: some View {
        @Bindable var devices = devices
        @Bindable var controller = controller
        List {
            if devices.paired.count > 1 {
                Section {
                    Picker("Device", selection: $devices.selectedUDID) {
                        ForEach(devices.paired) { Text(devices.name(of: $0.udid)).tag(String?.some($0.udid)) }
                    }
                    .disabled(controller.isWorking)
                }
            }
            if let step = devices.step {
                Section { ConnectionStepLabel(step: step) }
            }
            if let error = controller.error {
                Section { ErrorRow(message: error) { controller.load(devices: devices) } }
            }
            if !apps.isEmpty {
                Section {
                    Toggle("Refresh automatically", isOn: $controller.isAutomatic)
                    Button("Refresh all", octicon: .sync) {
                        controller.refresh(apps.filter(controller.isKept), devices: devices, account: account)
                    }
                    .disabled(controller.isWorking || !apps.contains(where: controller.isKept))
                } footer: {
                    Text("""
                    Apps signed with a free account stop opening after 7 days. This gives them 7 new ones. The apps \
                    aren't installed again and keep their data. Automatically means when less than 3 days are left: \
                    when you open xtool, or while the iPhone charges. Apps with "Keep refreshed" off are left out.
                    """)
                }
                Section {
                    ForEach(apps) { app in
                        InstalledAppRow(
                            app: app, failure: controller.failures[app.id], isRefreshing: controller.current == app.id,
                            isDisabled: controller.isWorking,
                            isKept: Binding { controller.isKept(app) } set: { controller.setKept($0, app) }
                        ) {
                            controller.refresh([app], devices: devices, account: account)
                        }
                    }
                }
            }
        }
        .overlay {
            if apps.isEmpty, controller.error == nil, devices.step == nil {
                if controller.isLoading {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No apps to refresh", octicon: .package, size: 44)
                    } description: {
                        Text(devices.paired.isEmpty
                            ? "Add a device in Settings › Devices first."
                            : "Apps that you install with xtool are listed here. Those from the App Store don't expire.")
                    } actions: {
                        if !devices.paired.isEmpty {
                            Button("Look for apps") { controller.load(devices: devices) }.primaryButton()
                        }
                    }
                }
            }
        }
        .navigationTitle("Installed apps")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if controller.isWorking {
                ProgressView()
            } else {
                Button("Look again", octicon: .sync) { controller.load(devices: devices) }
                    .disabled(devices.paired.isEmpty)
            }
        }
        .task(id: devices.selectedUDID) {
            // Turning the VPN on only for this would be a surprise.
            controller.loadQuietly(devices: devices)
        }
    }
}

private struct InstalledAppRow: View {
    var app: InstalledApp
    var failure: String?
    var isRefreshing: Bool
    var isDisabled: Bool
    @Binding var isKept: Bool
    var refresh: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            status
            Toggle("Keep refreshed", isOn: $isKept).font(.subheadline)
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.isThisApp ? String(localized: "\(app.name) (this app)") : app.name)
                Text(app.expiresAt < .now ? "Expired \(app.expiresAt.relative)" : "Expires \(app.expiresAt.relativeInDays)")
                    .font(.caption).foregroundStyle(.secondary)
                if let failure {
                    Text(failure).font(.caption)
                }
            }
            Spacer(minLength: 0)
            if isRefreshing {
                ProgressView()
            } else {
                Button("Refresh", action: refresh).buttonStyle(.bordered).disabled(isDisabled)
            }
        }
    }
}
