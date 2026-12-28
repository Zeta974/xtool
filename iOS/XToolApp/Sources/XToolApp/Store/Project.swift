import Foundation

/// A repo the user added to the app.
struct Project: Codable, Hashable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable {
        /// Picked from the signed-in user's GitHub repos.
        case gitHub
        /// Added by pasting a link.
        case link
    }

    var owner: String
    var name: String
    var branch: String
    var defaultBranch: String
    var isPrivate: Bool
    var summary: String?
    var language: String?
    var source: Source
    var pinned: Bool = false
    var addedAt: Date = .now
    var lastOpenedAt: Date?
    /// The Actions workflow the Build tab runs for this project.
    var buildWorkflowID: Int?
    /// What to build, if the repo has several projects: a path in it.
    var projectFile: String?
    /// The app to build, if that has several: a target's name.
    var target: String?
    /// Which SDK to build it with: the ID of an ``InstalledSDK``.
    var sdk: String?

    var id: String { fullName }
    var fullName: String { "\(owner)/\(name)" }
    var webURL: URL { URL(string: "https://github.com/\(fullName)")! }

    init(repo: GitHubRepo, branch: String? = nil, source: Source) {
        owner = repo.owner.login
        name = repo.name
        defaultBranch = repo.defaultBranch
        self.branch = branch ?? repo.defaultBranch
        isPrivate = repo.isPrivate
        summary = repo.description
        language = repo.language
        self.source = source
    }
}
