import Dependencies
import SwiftUI

struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.gitHub) private var gitHub
    var projectID: Project.ID

    @State private var repo: GitHubRepo?
    @State private var languages: [(name: String, share: Double)] = []
    @State private var branches: [GitHubBranch] = []
    @State private var openPRs: Int?
    @State private var openIssues: Int?
    @State private var latestRun: GitHubRun?
    @State private var latestRelease: GitHubRelease?
    @State private var lastCommit: GitHubCommitSummary?
    @State private var error: String?

    var body: some View {
        if let project = store.project(id: projectID) {
            content(project)
        } else {
            EmptyState("Project removed", octicon: .repo)
        }
    }

    private func content(_ project: Project) -> some View {
        List {
            // In a header and not in a row, whose rounded corners would cut into it.
            Section {
                if let error { ErrorRow(message: error) { await load(project) } }
            } header: {
                VStack(alignment: .leading, spacing: 14) {
                    about(project)
                    actions(project)
                }
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            }

            gitHubSection(project)
            codeSection(project)
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(project) }
        .task(id: project.branch) { await load(project) }
        .refreshable { await load(project) }
        .onAppear { store.update(project.id) { $0.lastOpenedAt = .now } }
    }

    private func gitHubSection(_ project: Project) -> some View {
        Section {
            NavigationLink {
                PullRequestsView(project: project)
            } label: {
                LabeledContent {
                    Text(openPRs.map(Self.count) ?? "")
                } label: {
                    Label("Pull requests", tile: .gitPullRequest, Primer.accentEmphasis)
                }
            }
            NavigationLink {
                IssuesView(project: project)
            } label: {
                LabeledContent {
                    Text(openIssues.map(Self.count) ?? "")
                } label: {
                    Label("Issues", tile: .issueOpened, Primer.successEmphasis)
                }
            }
            NavigationLink {
                RunsView(project: project)
            } label: {
                LabeledContent {
                    if let latestRun {
                        HStack(spacing: 5) {
                            Image(octicon: latestRun.outcome.octicon, size: 15)
                            Text(latestRun.outcome.title)
                        }
                        .foregroundStyle(latestRun.outcome.color)
                    }
                } label: {
                    Label("Actions", tile: .play, Primer.attentionEmphasis)
                }
            }
            NavigationLink {
                ReleasesView(project: project)
            } label: {
                LabeledContent {
                    Text(latestRelease?.tagName ?? "").lineLimit(1).truncationMode(.middle)
                } label: {
                    Label("Releases", tile: .tag, Primer.severeEmphasis)
                }
            }
        }
    }

    private func codeSection(_ project: Project) -> some View {
        Section {
            NavigationLink {
                FilesView(project: project, path: "")
            } label: {
                Label("Files", tile: .code, Primer.neutralEmphasis)
            }
            NavigationLink {
                HistoryView(project: project)
            } label: {
                LabeledContent {
                    Text(lastCommit?.commit.author?.date?.relative ?? "")
                } label: {
                    Label("Commits", tile: .gitCommit, Primer.neutralEmphasis)
                }
            }
        }
    }

    /// A page of 50 is all that's asked for.
    private nonisolated static func count(_ number: Int) -> String {
        number >= 50 ? "50+" : "\(number)"
    }

    // MARK: Header

    @ViewBuilder
    private func about(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Avatar(owner: project.owner, size: 24)
                Text(project.owner).font(.body).foregroundStyle(.secondary)
                Spacer()
                if repo?.archived == true { StatusChip(text: "Archived", color: Primer.attention) }
                if project.isPrivate { StatusChip(text: "Private", color: Primer.muted) }
            }
            Text(project.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
            if let parent = repo?.parent {
                Link(destination: parent.htmlURL) {
                    HStack(spacing: 5) {
                        Image(octicon: .repoForked, size: 13)
                        Text("Forked from \(Text(parent.fullName).foregroundStyle(Primer.accent))")
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
            }
            if let summary = repo?.description ?? project.summary, !summary.isEmpty {
                Text(summary).padding(.top, 2)
            }
            if let repo { facts(repo) }
            if !languages.isEmpty { LanguageBar(languages: languages) }
            if let topics = repo?.topics, !topics.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(topics, id: \.self) { StatusChip(text: "\($0)", color: Primer.accent) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func facts(_ repo: GitHubRepo) -> some View {
        HStack(spacing: 16) {
            fact(.starFill, Primer.attention, "\(repo.stargazersCount ?? 0) stars")
            fact(.repoForked, Primer.muted, "\(repo.forksCount ?? 0) forks")
            if let license = repo.license?.spdxID, license != "NOASSERTION" {
                fact(.law, Primer.muted, "\(license)")
            }
        }
        .lineLimit(1)
        .foregroundStyle(.secondary)
    }

    private func fact(_ octicon: Octicon, _ color: Color, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Image(octicon: octicon, size: 15).foregroundStyle(color)
            Text(text)
        }
    }

    private func actions(_ project: Project) -> some View {
        HStack(spacing: 10) {
            Button {
                model.openBuild(for: project)
            } label: {
                HStack(spacing: 8) {
                    Image(octicon: .play)
                    Text("Build").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .primaryButton()

            Menu {
                Picker("Branch", selection: Binding(
                    get: { project.branch },
                    set: { name in store.update(project.id) { $0.branch = name } }
                )) {
                    if !branches.contains(where: { $0.name == project.branch }) {
                        Text(project.branch).tag(project.branch)
                    }
                    ForEach(branches) { Text($0.name).tag($0.name) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Image(octicon: .gitBranch, size: 16)
                    Text(project.branch).lineLimit(1).truncationMode(.middle)
                    Image(octicon: .chevronDown, size: 13)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: 150)
            }
            .buttonStyle(.bordered)
            .tint(Primer.neutralEmphasis)
            .fixedSize()
        }
        .font(.body)
        .controlSize(.large)
    }

    @ToolbarContentBuilder
    private func toolbar(_ project: Project) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Link(destination: project.webURL) {
                Label("Open on GitHub", octicon: .markGithub, size: 21)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button(project.pinned ? "Unpin" : "Pin", octicon: project.pinned ? .pinSlash : .pin) {
                    store.update(project.id) { $0.pinned.toggle() }
                }
                ShareLink(item: project.webURL)
                Button(role: .destructive) {
                    store.remove(project.id)
                    dismiss()
                } label: {
                    Label { Text("Remove from app") } icon: { Image(destructive: .trash) }
                }
            } label: {
                Label("More", octicon: .kebabHorizontal)
            }
        }
    }

    // MARK: Loading

    private func load(_ project: Project) async {
        let name = project.fullName
        let branch = project.branch
        let api = gitHub
        // Issues or Actions may be turned off for a repo, so only the repo itself has to answer.
        async let languages = try? api.languages(name)
        async let branches = try? api.branches(name)
        async let pulls = try? api.pullRequests(name)
        async let issues = try? api.issues(name)
        async let commits = try? api.commits(name, branch: branch)
        async let runs = try? api.runs(name, branch: branch, count: 1)
        async let releases = try? api.releases(name)
        do {
            let repo = try await api.repo(name)
            self.repo = repo
            error = nil
            store.update(project.id) {
                $0.summary = repo.description
                $0.language = repo.language
                $0.isPrivate = repo.isPrivate
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
        self.languages = await languages ?? self.languages
        self.branches = await branches ?? self.branches
        openPRs = await pulls?.count ?? openPRs
        openIssues = await issues?.count ?? openIssues
        lastCommit = await commits?.first ?? lastCommit
        latestRun = await runs?.first ?? latestRun
        latestRelease = await releases?.first ?? latestRelease
    }
}
