import Dependencies
import Foundation
import Observation

enum AppTab: Hashable {
    case projects, build, settings, search
}

/// State shared by the tabs: the projects, the GitHub account and the build in progress.
@MainActor
@Observable
final class AppModel {
    var tab: AppTab = .projects
    let projects = ProjectStore()
    let build = BuildController()
    let account = AccountController()
    let devices = DeviceController()
    let install = InstallController()
    let console = ConsoleController()
    let parity = ParityController()
    let sdk = SDKController()

    private(set) var user: GitHubUser?
    private(set) var tokenKind: StoredToken.Kind?
    private(set) var tokenExpiresAt: Date?

    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored @Dependency(\.gitHubAuth) private var auth

    var isSignedIn: Bool { tokenKind != nil }

    /// Reads the saved token and who it belongs to.
    func refreshAccount() async {
        let token = await auth.current()
        tokenKind = token?.kind
        tokenExpiresAt = token?.expiresAt
        guard token != nil else {
            user = nil
            return
        }
        user = try? await gitHub.me()
    }

    func signOut() async {
        await auth.signOut()
        await refreshAccount()
    }

    /// Opens a project in the Build tab.
    func openBuild(for project: Project) {
        build.select(project)
        tab = .build
    }
}
