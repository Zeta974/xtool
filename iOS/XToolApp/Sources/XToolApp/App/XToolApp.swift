import SwiftUI

@main
struct XToolApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance: Appearance = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.projects)
                .environment(model.build)
                .preferredColorScheme(appearance.colorScheme)
                .task { await model.refreshAccount() }
        }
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
        TabView(selection: $model.tab) {
            Tab("Projects", systemImage: "folder", value: AppTab.projects) {
                ProjectsView()
            }
            Tab("Build", systemImage: "hammer", value: AppTab.build) {
                BuildView()
            }
            .badge(model.build.isRunning ? 1 : 0)
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .tint(.accentColor)
    }
}
