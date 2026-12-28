import Dependencies
import SwiftUI

/// The search tab: the user's projects, code in those projects and repos on GitHub.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Dependency(\.gitHub) private var gitHub

    @State private var query = ""
    @State private var scope: Scope = .all
    @State private var repos: [GitHubRepo] = []
    @State private var code: [GitHubCodeSearch.Item] = []
    @State private var error: String?
    @State private var isSearching = false

    enum Scope: Hashable { case all, projects, code, gitHub }

    private var projects: [Project] {
        store.projects.filter {
            $0.fullName.localizedCaseInsensitiveContains(query) || ($0.summary ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    if !store.recent.isEmpty {
                        Section("Recent projects") {
                            ForEach(store.recent.prefix(5)) { project in
                                NavigationLink(value: project.id) { ProjectRow(project: project) }
                            }
                        }
                    }
                } else {
                    if scope == .all || scope == .projects, !projects.isEmpty {
                        Section("Projects") {
                            ForEach(projects) { project in
                                NavigationLink(value: project.id) { ProjectRow(project: project) }
                            }
                        }
                    }
                    if scope == .all || scope == .code {
                        codeSection
                    }
                    if scope == .all || scope == .gitHub, !repos.isEmpty {
                        Section("On GitHub") {
                            ForEach(repos) { repo in repoRow(repo) }
                        }
                    }
                    if let error {
                        Section { Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention) }
                    }
                }
            }
            .overlay {
                if isSearching && repos.isEmpty && code.isEmpty {
                    ProgressView()
                } else if !query.isEmpty && !isSearching && projects.isEmpty && repos.isEmpty && code.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .safeAreaBar(edge: .top) {
                ChipBar {
                    ChipPicker(selection: $scope, options: [
                        ChipOption(.all, String(localized: "All")),
                        ChipOption(.projects, String(localized: "Projects"), .repo),
                        ChipOption(.code, String(localized: "Code"), .code),
                        ChipOption(.gitHub, "GitHub", .markGithub),
                    ])
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: Project.ID.self) { ProjectDetailView(projectID: $0) }
            .searchable(text: $query, prompt: "Projects, code, GitHub")
            .task(id: query) { await search() }
        }
    }

    @ViewBuilder
    private var codeSection: some View {
        if !code.isEmpty {
            Section("Code") {
                ForEach(code) { item in
                    NavigationLink {
                        FileView(project: project(for: item.repository), path: item.path)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label { Text(item.name) } icon: { FileIcon(name: item.name) }
                                .font(.subheadline.weight(.semibold))
                            Text("\(item.repository.name) · \(item.path)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        } else if !model.isSignedIn, scope == .code {
            Section {
                Text("Code search needs a GitHub sign-in.").foregroundStyle(.secondary)
            }
        }
    }

    private func repoRow(_ repo: GitHubRepo) -> some View {
        HStack(spacing: 12) {
            Avatar(owner: repo.owner.login, size: 36, isRound: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.fullName).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Image(octicon: .starFill, size: 12).foregroundStyle(Primer.attention)
                        Text((repo.stargazersCount ?? 0).formatted(.number.notation(.compactName)))
                    }
                    if let language = repo.language { LanguageTag(name: language) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.contains(repo.fullName) {
                Image(octicon: .check).foregroundStyle(.tint).accessibilityLabel("Added")
            } else {
                Button("Add") { store.add(Project(repo: repo, source: .link)) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private func project(for repo: GitHubRepo) -> Project {
        store.project(id: repo.fullName) ?? Project(repo: repo, source: .link)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else {
            repos = []
            code = []
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        error = nil
        let api = gitHub
        async let foundRepos = api.searchRepos(text)
        let names = store.projects.map(\.fullName)
        if model.isSignedIn, !names.isEmpty {
            code = (try? await gitHub.searchCode(text, in: names)) ?? []
        } else {
            code = []
        }
        do {
            repos = try await foundRepos
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
