import Dependencies
import SwiftUI

struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.gitHub) private var gitHub
    var projectID: Project.ID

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
            ContentUnavailableView("Project removed", systemImage: "folder")
        }
    }

    private func content(_ project: Project) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(project.owner).font(.subheadline).foregroundStyle(.secondary)
                    if let summary = project.summary, !summary.isEmpty {
                        Text(summary).font(.subheadline)
                    }
                    HStack(spacing: 8) {
                        branchMenu(project)
                        if project.isPrivate { StatusChip(text: "Private", color: .secondary) }
                        if let language = project.language { StatusChip(text: "\(language)", color: .indigo) }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))

                Button {
                    model.openBuild(for: project)
                } label: {
                    Label("Build", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let error {
                Section { ErrorRow(message: error) { await load(project) } }
            }

            Section("Code") {
                NavigationLink {
                    FilesView(project: project, path: "")
                } label: {
                    Label("Files", systemImage: "doc")
                }
                NavigationLink {
                    HistoryView(project: project)
                } label: {
                    LabeledContent {
                        Text(lastCommit?.commit.author?.date?.relative ?? "")
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                }
            }

            Section("GitHub") {
                NavigationLink {
                    PullRequestsView(project: project)
                } label: {
                    LabeledContent {
                        Text(openPRs.map { String(localized: "\($0) open") } ?? "")
                    } label: {
                        Label("Pull requests", systemImage: "arrow.triangle.pull")
                    }
                }
                NavigationLink {
                    IssuesView(project: project)
                } label: {
                    LabeledContent {
                        Text(openIssues.map { String(localized: "\($0) open") } ?? "")
                    } label: {
                        Label("Issues", systemImage: "smallcircle.filled.circle")
                    }
                }
                NavigationLink {
                    RunsView(project: project)
                } label: {
                    LabeledContent {
                        if let latestRun {
                            Text(latestRun.outcome.title).foregroundStyle(latestRun.outcome.color)
                        }
                    } label: {
                        Label("Actions", systemImage: "play.circle")
                    }
                }
                NavigationLink {
                    ReleasesView(project: project)
                } label: {
                    LabeledContent {
                        Text(latestRelease?.tagName ?? "")
                    } label: {
                        Label("Releases", systemImage: "shippingbox")
                    }
                }
            }
        }
        .navigationTitle(project.name)
        .toolbar { toolbar(project) }
        .task(id: project.branch) { await load(project) }
        .refreshable { await load(project) }
        .onAppear { store.update(project.id) { $0.lastOpenedAt = .now } }
    }

    @ToolbarContentBuilder
    private func toolbar(_ project: Project) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Link(destination: project.webURL) {
                Label("Open on GitHub", systemImage: "arrow.up.forward.square")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Button(project.pinned ? "Unpin" : "Pin", systemImage: "pin") {
                    store.update(project.id) { $0.pinned.toggle() }
                }
                ShareLink(item: project.webURL)
                Button("Remove from app", systemImage: "trash", role: .destructive) {
                    store.remove(project.id)
                    dismiss()
                }
            }
        }
    }

    private func branchMenu(_ project: Project) -> some View {
        Menu {
            Picker("Branch", selection: Binding(
                get: { project.branch },
                set: { name in store.update(project.id) { $0.branch = name } }
            )) {
                if branches.isEmpty { Text(project.branch).tag(project.branch) }
                ForEach(branches) { Text($0.name).tag($0.name) }
            }
        } label: {
            Label(project.branch, systemImage: "arrow.triangle.branch")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.background, in: .capsule)
        }
    }

    private func load(_ project: Project) async {
        let repo = project.fullName
        let branch = project.branch
        let api = gitHub
        do {
            async let branches = api.branches(repo)
            async let pulls = api.pullRequests(repo)
            async let issues = api.issues(repo)
            async let commits = api.commits(repo, branch: branch)
            self.branches = try await branches
            openPRs = (try await pulls).count
            openIssues = (try await issues).count
            lastCommit = (try await commits).first
            latestRun = try? await gitHub.runs(repo, branch: project.branch, count: 1).first
            latestRelease = try? await gitHub.releases(repo).first
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
