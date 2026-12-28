import Dependencies
import SwiftUI

/// Open or closed, for pull requests and issues
private struct StateChips: View {
    @Binding var state: String
    var octicon: Octicon

    var body: some View {
        ChipBar {
            ChipPicker(selection: $state, options: [
                ChipOption("open", String(localized: "Open"), octicon),
                ChipOption("closed", String(localized: "Closed"), .check),
            ])
        }
    }
}

struct PullRequestsView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    @State private var state = "open"

    var body: some View {
        RemoteList(title: "Pull requests", empty: "No pull requests", octicon: .gitPullRequest, key: state) {
            try await gitHub.pullRequests(project.fullName, state: state)
        } rows: { pulls in
            ForEach(pulls) { pull in
                PageLink(url: pull.htmlURL) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(octicon: pull.octicon, size: 18).foregroundStyle(pull.color)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(pull.title).font(.subheadline.weight(.semibold))
                            HStack(spacing: 6) {
                                Avatar(url: pull.user?.avatarURL)
                                Text("#\(String(pull.number)) · \(pull.updatedAt?.relative ?? "")")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            HStack(spacing: 4) {
                                Image(octicon: .gitBranch, size: 12)
                                Text(pull.head.ref).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.caption.monospaced())
                            .foregroundStyle(Primer.accent)
                        }
                        Spacer(minLength: 0)
                        if pull.draft == true { StatusChip(text: "Draft", color: Primer.muted) }
                    }
                }
            }
        }
        .safeAreaBar(edge: .top) { StateChips(state: $state, octicon: .gitPullRequest) }
    }
}

extension GitHubPullRequest {
    fileprivate var octicon: Octicon {
        if mergedAt != nil { return .gitMerge }
        if state != "open" { return .gitPullRequestClosed }
        return draft == true ? .gitPullRequestDraft : .gitPullRequest
    }

    fileprivate var color: Color {
        if mergedAt != nil { return Primer.done }
        if state != "open" { return Primer.danger }
        return draft == true ? Primer.muted : Primer.success
    }
}

struct IssuesView: View {
    @Dependency(\.gitHub) private var gitHub
    @Environment(AppModel.self) private var model
    var project: Project
    @State private var state = "open"
    @State private var isWriting = false
    @State private var reloads = 0

    var body: some View {
        RemoteList(title: "Issues", empty: "No issues", octicon: .issueOpened, key: "\(state) \(reloads)") {
            try await gitHub.issues(project.fullName, state: state)
        } rows: { issues in
            ForEach(issues) { issue in
                PageLink(url: issue.htmlURL) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(octicon: issue.state == "open" ? .issueOpened : .issueClosed, size: 18)
                            .foregroundStyle(issue.state == "open" ? Primer.success : Primer.done)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(issue.title).font(.subheadline.weight(.semibold))
                            HStack(spacing: 6) {
                                Avatar(url: issue.user?.avatarURL)
                                Text("#\(String(issue.number)) · \(issue.updatedAt?.relative ?? "")")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            if !issue.labels.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(issue.labels.prefix(3), id: \.name) { label in
                                        let color = Color(hex: label.color) ?? Primer.muted
                                        StatusChip(text: "\(label.name)", color: color)
                                    }
                                }
                                .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaBar(edge: .top) { StateChips(state: $state, octicon: .issueOpened) }
        .toolbar {
            Button("New issue", octicon: .plus) { isWriting = true }
                .disabled(!model.isSignedIn)
        }
        .sheet(isPresented: $isWriting, onDismiss: { reloads += 1 }, content: {
            NewIssueView(project: project)
        })
    }
}

private struct NewIssueView: View {
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    @State private var title = ""
    @State private var bodyText = ""
    @State private var error: String?
    @State private var isSending = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                TextField("What happened", text: $bodyText, axis: .vertical)
                    .lineLimit(5...12)
                if let error { Text(error).foregroundStyle(Primer.attention) }
            }
            .navigationTitle("New issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task {
                            isSending = true
                            defer { isSending = false }
                            do {
                                _ = try await gitHub.createIssue(project.fullName, title: title, body: bodyText)
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    }
                    .disabled(title.isEmpty || isSending)
                }
            }
        }
    }
}

struct RunsView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project

    var body: some View {
        RemoteList(title: "Actions", empty: "No runs yet", octicon: .play) {
            try await gitHub.runs(project.fullName, count: 30)
        } rows: { runs in
            ForEach(runs) { run in
                PageLink(url: run.htmlURL) {
                    HStack(alignment: .top, spacing: 10) {
                        OutcomeIcon(outcome: run.outcome)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(run.displayTitle ?? run.name ?? "Run")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            Text("\(run.name ?? "") #\(String(run.runNumber)) · \(run.createdAt?.relative ?? "")")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            HStack(spacing: 4) {
                                Image(octicon: .gitBranch, size: 12)
                                Text(run.headBranch ?? "").lineLimit(1).truncationMode(.middle)
                            }
                            .font(.caption.monospaced())
                            .foregroundStyle(Primer.accent)
                        }
                    }
                }
            }
        }
    }
}

struct ReleasesView: View {
    @Dependency(\.gitHub) private var gitHub
    @Environment(InstallController.self) private var install
    var project: Project

    var body: some View {
        RemoteList(title: "Releases", empty: "No releases", octicon: .tag) {
            try await gitHub.releases(project.fullName)
        } rows: { releases in
            ForEach(releases) { release in
                Section { content(release) }
            }
        }
    }

    @ViewBuilder
    private func content(_ release: GitHubRelease) -> some View {
        PageLink(url: release.htmlURL) {
            VStack(alignment: .leading, spacing: 5) {
                Text(release.name.flatMap { $0.isEmpty ? nil : $0 } ?? release.tagName).font(.headline)
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(octicon: .tag, size: 13)
                        Text(release.tagName).lineLimit(1).truncationMode(.middle)
                    }
                    if release.prerelease { StatusChip(text: "Pre-release", color: Primer.attention) }
                    Spacer(minLength: 0)
                    Text(release.publishedAt?.relative ?? "")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        ForEach(release.assets) { asset in
            if asset.name.lowercased().hasSuffix(".ipa") {
                Button {
                    install.present(.release(repo: project.fullName, asset: asset))
                } label: {
                    AssetRow(asset: asset, octicon: .deviceMobile, action: "Install")
                }
                .buttonStyle(.plain)
            } else {
                PageLink(url: asset.browserDownloadURL) {
                    AssetRow(asset: asset, octicon: .download)
                }
            }
        }
    }
}

private struct AssetRow: View {
    var asset: GitHubRelease.Asset
    var octicon: Octicon
    var action: LocalizedStringKey?

    var body: some View {
        HStack(spacing: 10) {
            Image(octicon: octicon, size: 17).foregroundStyle(Primer.muted)
            Text(asset.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(asset.size.byteCount).foregroundStyle(.secondary)
            if let action { Text(action).fontWeight(.semibold).foregroundStyle(Primer.accent) }
        }
        .font(.subheadline)
        .contentShape(.rect)
    }
}

extension Color {
    /// GitHub label colours come as "d73a4a".
    init?(hex: String?) {
        guard let hex, hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
