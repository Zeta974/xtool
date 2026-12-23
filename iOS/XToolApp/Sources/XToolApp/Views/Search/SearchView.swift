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
                        Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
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
            .navigationTitle("Search")
            .navigationDestination(for: Project.ID.self) { ProjectDetailView(projectID: $0) }
            .searchable(text: $query, prompt: "Projects, code, GitHub")
            .searchScopes($scope) {
                Text("All").tag(Scope.all)
                Text("Projects").tag(Scope.projects)
                Text("Code").tag(Scope.code)
                Text("GitHub").tag(Scope.gitHub)
            }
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
                            Label(item.name, systemImage: FilesView.symbol(for: item.name)).font(.subheadline.weight(.semibold))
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
            ProjectBadge(name: repo.name, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.fullName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("★ \(repo.stargazersCount ?? 0)\(repo.language.map { " · \($0)" } ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.contains(repo.fullName) {
                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Added")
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
