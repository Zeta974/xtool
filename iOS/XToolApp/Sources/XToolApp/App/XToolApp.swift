import Dependencies
import SwiftUI

@main
struct XToolApp: App {
    @State private var model: AppModel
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
        _model = State(initialValue: AppModel())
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
                .environment(model.parity)
                .environment(model.sdk)
                .onOpenURL { url in
                    // an .ipa shared to the app, or opened with it in Files
                    if url.isFileURL { model.install.open(url) }
                }
                .preferredColorScheme(appearance.colorScheme)
                .task { await model.refreshAccount() }
                .task { await model.sdk.start() }
                .task { await model.devices.findNames() }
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

/// Three tabs, plus the search tab that iOS 26 shows as a round button beside the tab bar.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var install = model.install
        TabView(selection: $model.tab) {
            Tab(value: AppTab.projects) {
                ProjectsView()
            } label: {
                Label("Projects", octicon: .repo, size: 22)
            }
            Tab(value: AppTab.build) {
                BuildView()
            } label: {
                Label("Build", octicon: .tools, size: 22)
            }
            .badge(model.build.isRunning ? 1 : 0)
            Tab(value: AppTab.settings) {
                SettingsView()
            } label: {
                Label("Settings", octicon: .gear, size: 22)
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
}
