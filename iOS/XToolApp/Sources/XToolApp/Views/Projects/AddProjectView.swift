import Dependencies
import SwiftUI

/// Add a repo from the signed-in GitHub account, or by pasting a link (no account needed for public repos).
struct AddProjectView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Dependency(\.gitHub) private var gitHub

    @State private var linkText = ""
    @State private var lookup: Lookup = .idle
    @State private var branches: [GitHubBranch] = []
    @State private var branch = ""
    @State private var isSigningIn = false

    enum Lookup: Equatable {
        case idle, invalid, loading
        case found(GitHubRepo)
        case failed(String)
    }

    private var foundRepo: GitHubRepo? {
        if case .found(let repo) = lookup { repo } else { nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.isSignedIn {
                        NavigationLink {
                            RepoPickerView { repo in
                                store.add(Project(repo: repo, source: .gitHub))
                                dismiss()
                            }
                        } label: {
                            Label("Choose from my GitHub", octicon: .markGithub)
                        }
                    } else {
                        Button {
                            isSigningIn = true
                        } label: {
                            Label("Choose from my GitHub", octicon: .markGithub)
                        }
                    }
                } footer: {
                    Text("Sign in once to pick any repo, including private ones and organizations. You can skip this.")
                }

                Section {
                    HStack {
                        TextField("https://github.com/owner/repo", text: $linkText)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        PasteButton(payloadType: String.self) { strings in
                            if let first = strings.first { linkText = first }
                        }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                    }
                    lookupRow
                } header: {
                    Text("Or add by link")
                }

                if let repo = foundRepo {
                    Section("Options") {
                        Picker("Branch", selection: $branch) {
                            if branches.isEmpty {
                                Text(repo.defaultBranch).tag(repo.defaultBranch)
                            }
                            ForEach(branches) { Text($0.name).tag($0.name) }
                        }
                    }
                    if store.contains(repo.fullName) {
                        Section {
                            Label("Already in your projects. Adding it again switches its branch.", octicon: .info)
                                .font(.footnote)
                        }
                    }
                }

                Section {
                } footer: {
                    Text("Private repo without signing in? Add an access token in Settings › GitHub. Other git hosts come later.")
                }
            }
            .navigationTitle("Add project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let repo = foundRepo else { return }
                        store.add(Project(repo: repo, branch: branch, source: .link))
                        dismiss()
                    }
                    .disabled(foundRepo == nil)
                }
            }
            .task(id: linkText) { await look(up: linkText) }
            .sheet(isPresented: $isSigningIn) {
                SignInView()
            }
        }
    }

    @ViewBuilder
    private var lookupRow: some View {
        switch lookup {
        case .idle:
            EmptyView()
        case .invalid:
            Label("That isn't a GitHub repo link.", octicon: .question)
                .foregroundStyle(.secondary)
        case .loading:
            HStack { ProgressView(); Text("Looking it up…").foregroundStyle(.secondary) }
        case .failed(let message):
            Label(verbatim: message, octicon: .alert)
                .foregroundStyle(Primer.attention)
        case .found(let repo):
            HStack(alignment: .top, spacing: 12) {
                Avatar(owner: repo.owner.login, size: 40, isRound: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.fullName).font(.headline)
                    Text(repoFacts(repo))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let description = repo.description, !description.isEmpty {
                        Text(description).font(.footnote).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                StatusChip(text: "Found", color: Primer.success)
            }
        }
    }

    private func repoFacts(_ repo: GitHubRepo) -> String {
        var facts = [repo.isPrivate ? String(localized: "Private") : String(localized: "Public")]
        if let size = repo.size { facts.append((size * 1024).byteCount) }
        if let language = repo.language { facts.append(language) }
        return facts.joined(separator: " · ")
    }

    private func look(up text: String) async {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            lookup = .idle
            return
        }
        guard let link = RepoLink(text) else {
            lookup = .invalid
            return
        }
        // Wait for typing to pause.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        lookup = .loading
        do {
            let repo = try await gitHub.repo(link)
            guard !Task.isCancelled else { return }
            lookup = .found(repo)
            branch = link.branch ?? repo.defaultBranch
            branches = (try? await gitHub.branches(repo.fullName)) ?? []
        } catch {
            guard !Task.isCancelled else { return }
            lookup = .failed(error.localizedDescription)
        }
    }
}

/// The signed-in user's repos, newest push first.
struct RepoPickerView: View {
    @Environment(ProjectStore.self) private var store
    @Dependency(\.gitHub) private var gitHub
    var pick: (GitHubRepo) -> Void

    @State private var repos: [GitHubRepo] = []
    @State private var query = ""
    @State private var error: String?
    @State private var isLoading = true

    private var shown: [GitHubRepo] {
        query.isEmpty ? repos : repos.filter { $0.fullName.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await load() }
            }
            ForEach(shown) { repo in
                Button {
                    pick(repo)
                } label: {
                    HStack(spacing: 12) {
                        Avatar(owner: repo.owner.login, size: 40, isRound: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(repo.fullName).font(.headline).foregroundStyle(.primary)
                            Text(repo.pushedAt.map { String(localized: "Pushed \($0.relative)") } ?? repo.defaultBranch)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.contains(repo.fullName) {
                            Image(octicon: .check).foregroundStyle(.tint)
                        } else if repo.isPrivate {
                            Image(octicon: .lock).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .overlay { if isLoading && repos.isEmpty { ProgressView() } }
        .searchable(text: $query, prompt: "Filter repos")
        .navigationTitle("My GitHub")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            repos = try await gitHub.myRepos()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
