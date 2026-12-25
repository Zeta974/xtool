import Dependencies
import SwiftUI

/// Picks any GitHub repo: one used before, a project, the person's own, by link, or found on GitHub.
struct RepoChooser: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Dependency(\.gitHub) private var gitHub
    var recent: [String]
    var choose: (String) -> Void

    @State private var query = ""
    @State private var mine: [GitHubRepo] = []
    @State private var found: [GitHubRepo] = []
    @State private var error: String?

    private var projects: [String] { store.projects.map(\.fullName).filter { !recent.contains($0) } }

    private var others: [GitHubRepo] {
        mine.filter { !recent.contains($0.fullName) && !projects.contains($0.fullName) }
    }

    private var known: Set<String> { Set(recent + projects + others.map(\.fullName)) }

    /// A repo named in full, by its link or as owner/name
    private var named: String? { RepoLink(query)?.fullName }

    var body: some View {
        List {
            if let named, !known.contains(named) {
                Section { row(named) }
            }
            section("Used before", recent)
            section("Your projects", projects)
            section("Your GitHub", others.map(\.fullName), hidden: Set(others.filter(\.isPrivate).map(\.fullName)))
            section(
                "On GitHub", found.map(\.fullName).filter { !known.contains($0) && $0 != named }, isFiltered: false
            )
            if let error { ErrorRow(message: error) }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or link")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Repository")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard model.isSignedIn else { return }
            do { mine = try await gitHub.myRepos() } catch { self.error = error.userMessage }
        }
        .task(id: query) { await search() }
    }

    @ViewBuilder
    private func section(
        _ title: LocalizedStringKey, _ names: [String], hidden: Set<String> = [], isFiltered: Bool = true
    ) -> some View {
        let shown = isFiltered && !query.isEmpty
            ? names.filter { $0.localizedCaseInsensitiveContains(named ?? query) } : names
        if !shown.isEmpty {
            Section(title) {
                ForEach(shown, id: \.self) { row($0, isPrivate: hidden.contains($0)) }
            }
        }
    }

    private func row(_ name: String, isPrivate: Bool = false) -> some View {
        Button {
            choose(name)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Avatar(owner: String(name.prefix { $0 != "/" }), size: 28, isRound: false)
                Text(verbatim: name).foregroundStyle(Color.primary)
                Spacer()
                if isPrivate { Image(octicon: .lock, size: 14).foregroundStyle(.secondary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count > 1, named == nil else {
            found = []
            return
        }
        // Wait for typing to pause.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        do {
            let repos = try await gitHub.searchRepos(text)
            guard !Task.isCancelled else { return }
            found = repos
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }
}
