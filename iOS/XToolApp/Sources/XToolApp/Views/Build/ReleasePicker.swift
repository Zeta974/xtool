import Dependencies
import SwiftUI

/// Picks an app from the releases of any repo. Builds that xtool had Xcode make come first, by project.
struct ReleasePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Environment(ParityController.self) private var parity
    @Dependency(\.gitHub) private var gitHub
    var choose: (ParityController.Input) -> Void

    @State private var repo: String?
    @State private var releases: [GitHubRelease] = []
    @State private var error: String?
    @State private var isLoading = false
    @State private var deleting: GitHubRelease?

    private struct XcodeBuild: Identifiable {
        var reference: XcodeReference
        var release: GitHubRelease
        var asset: GitHubRelease.Asset
        var id: Int { release.id }
    }

    private struct Group: Identifiable {
        var project: String
        var builds: [XcodeBuild]
        var id: String { project }
    }

    private static func isApp(_ asset: GitHubRelease.Asset) -> Bool {
        let name = asset.name.lowercased()
        return name.hasSuffix(".ipa") || (name.hasSuffix(".zip") && name.contains("app"))
    }

    /// Newest first, as are the projects by their newest build
    private var groups: [Group] {
        var groups: [Group] = []
        let builds = releases.compactMap { release -> XcodeBuild? in
            guard let reference = XcodeReference(tag: release.tagName),
                  let asset = release.assets.first(where: { $0.name == XcodeReference.asset })
            else { return nil }
            return XcodeBuild(reference: reference, release: release, asset: asset)
        }
        let sorted = builds.sorted { ($0.release.publishedAt ?? .distantPast) > ($1.release.publishedAt ?? .distantPast) }
        for build in sorted {
            if let index = groups.firstIndex(where: { $0.project == build.reference.project }) {
                groups[index].builds.append(build)
            } else {
                groups.append(Group(project: build.reference.project, builds: [build]))
            }
        }
        return groups
    }

    private var otherReleases: [GitHubRelease] {
        releases.filter { XcodeReference(tag: $0.tagName) == nil && $0.assets.contains(where: Self.isApp) }
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    RepoChooser(recent: parity.places) { repo = $0 }
                } label: {
                    LabeledContent("Repository", value: repo ?? String(localized: "Choose"))
                }
                if let error { ErrorRow(message: error) { await load() } }
                ForEach(groups) { group in
                    Section("Xcode builds of \(group.project)") {
                        ForEach(group.builds) { row($0) }
                    }
                }
                ForEach(otherReleases) { release in
                    Section(release.tagName) {
                        ForEach(release.assets.filter(Self.isApp)) { asset in
                            Button { pick(release, asset) } label: {
                                LabeledContent(asset.name, value: asset.size.byteCount)
                            }
                            .tint(.primary)
                        }
                    }
                }
            }
            .overlay {
                if isLoading, releases.isEmpty {
                    ProgressView()
                } else if repo == nil {
                    EmptyState("Choose a repository", octicon: .repo)
                } else if groups.isEmpty, otherReleases.isEmpty, error == nil {
                    EmptyState("No apps in its releases", octicon: .package)
                }
            }
            .navigationTitle("GitHub release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .confirmationDialog(
                "Delete this Xcode build from GitHub? It can't be undone.",
                isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                titleVisibility: .visible, presenting: deleting
            ) { release in
                Button("Delete build", role: .destructive) { Task { await delete(release) } }
            }
            .onAppear { repo = repo ?? parity.places.first ?? store.projects.first?.fullName }
            .task(id: repo) { await load() }
        }
    }

    private func row(_ build: XcodeBuild) -> some View {
        Button { pick(build.release, build.asset) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: [
                    build.reference.configuration?.capitalized, build.reference.xcode.map { "Xcode \($0)" },
                ].compactMap(\.self).joined(separator: " · "))
                Text(verbatim: [
                    String(build.reference.commit.prefix(7)), build.release.publishedAt?.relative,
                    build.asset.size.byteCount,
                ].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .tint(.primary)
        .swipeActions {
            if model.isSignedIn {
                // Without the destructive role, which would take the row away before the question is answered.
                Button("Delete", octicon: .trash) { deleting = build.release }.tint(Primer.dangerEmphasis)
            }
        }
    }

    private func pick(_ release: GitHubRelease, _ asset: GitHubRelease.Asset) {
        guard let repo else { return }
        choose(.release(repo: repo, tag: release.tagName, asset: asset))
        dismiss()
    }

    private func delete(_ release: GitHubRelease) async {
        guard let repo else { return }
        do {
            try await gitHub.delete(release, from: repo)
            releases.removeAll { $0.id == release.id }
        } catch {
            self.error = error.userMessage
        }
    }

    private func load() async {
        guard let repo else { return }
        releases = []
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await gitHub.releases(repo, count: 100)
            guard !Task.isCancelled else { return }
            releases = loaded
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.userMessage
        }
    }
}
