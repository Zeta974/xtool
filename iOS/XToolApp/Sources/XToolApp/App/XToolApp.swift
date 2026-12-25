import Dependencies
import SwiftUI

@main
struct XToolApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance: Appearance = .system

    init() {
        // Writing to a connection whose other end is closed would end the app, e.g. when the
        // device's log is stopped while the device is still sending.
        signal(SIGPIPE, SIG_IGN)
        #if canImport(XKit)
        // Before anything reads a dependency.
        prepareDependencies { $0.useKeychainForXKit() }
        DeviceClient.receiveSetup()
        #endif
        let model = AppModel()
        _model = State(initialValue: model)
        BackgroundRefresh.register {
            let succeeded = await model.refreshDueApps()
            // iOS only does it once for each time it's asked.
            model.refresh.schedule()
            return succeeded
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.projects)
                .environment(model.build)
                .environment(model.account)
                .environment(model.devices)
                .environment(model.install)
                .environment(model.console)
                .environment(model.debug)
                .environment(model.parity)
                .environment(model.sdk)
                .environment(model.metal)
                .environment(model.refresh)
                .environment(model.update)
                .onOpenURL { url in
                    // an .ipa shared to the app, or opened with it in Files
                    if url.isFileURL { model.install.open(url) } else { MobileData.handle(url) }
                }
                .preferredColorScheme(appearance.colorScheme)
                .onChange(of: scenePhase) {
                    guard scenePhase == .active else { return }
                    Notice.clear(.build)
                    model.sdk.appBecameActive()
                }
                .task { await model.refreshAccount() }
                .task {
                    model.sdk.getMetal = { [sdk = model.sdk, metal = model.metal] in
                        metal.download(for: $0, of: sdk.installed)
                    }
                    await model.sdk.start()
                }
                .task {
                    await model.devices.findNames()
                    await model.refreshDueApps()
                }
                .onChange(of: model.install.phase) {
                    // To know when the new app expires
                    if case .installed = model.install.phase { Task { await model.refreshDueApps() } }
                }
                .task { await MobileData.restoreIfNeeded() }
        }
        // iOS starts the app for this when Xcode is downloaded.
        .backgroundTask(.urlSession(BackgroundDownload.identifier)) {}
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Four tabs with only icons, plus the search tab that iOS 26 shows as a round button beside the tab bar.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var install = model.install
        TabView(selection: $model.tab) {
            Tab(value: AppTab.projects) {
                ProjectsView()
            } label: {
                icon("Projects", .repo)
            }
            Tab(value: AppTab.build) {
                BuildView()
            } label: {
                icon("Build", .tools)
            }
            .badge(model.build.isRunning ? 1 : 0)
            Tab(value: AppTab.debug) {
                DebugView()
            } label: {
                icon("Debug", .bug)
            }
            Tab(value: AppTab.settings) {
                SettingsView()
            } label: {
                icon("Settings", .gear)
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .tint(Primer.accent)
        .sheet(isPresented: $install.isPresented) {
            InstallView()
        }
        // The sheet has its own: only what's on top can ask.
        .revocationAlert(for: install, isActive: !install.isPresented)
    }

    private func icon(_ name: LocalizedStringKey, _ octicon: Octicon) -> some View {
        Image(octicon: octicon, size: 24).accessibilityLabel(name)
    }
}
