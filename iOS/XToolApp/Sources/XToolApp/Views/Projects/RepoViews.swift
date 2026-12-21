import Dependencies
import SwiftUI

/// Loads a list from GitHub with pull-to-refresh and an error row.
private struct RemoteList<Item: Identifiable & Sendable, Row: View>: View {
    var title: LocalizedStringKey
    var empty: LocalizedStringKey
    var load: () async throws -> [Item]
    @ViewBuilder var row: (Item) -> Row

    @State private var items: [Item] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await reload() }
            }
            ForEach(items) { row($0) }
        }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView()
            } else if !isLoading && items.isEmpty && error == nil {
                ContentUnavailableView(empty, systemImage: "tray")
            }
        }
        .navigationTitle(title)
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await load()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct HistoryView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project

    var body: some View {
        RemoteList(title: "History", empty: "No commits") {
            try await gitHub.commits(project.fullName, branch: project.branch)
        } row: { commit in
            Link(destination: commit.htmlURL) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(commit.commit.message.components(separatedBy: "\n").first ?? "")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    let author = commit.commit.author
                    Text("\(String(commit.sha.prefix(7))) · \(author?.name ?? "") · \(author?.date?.relative ?? "")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PullRequestsView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    @State private var state = "open"

    var body: some View {
        RemoteList(title: "Pull requests", empty: "No pull requests") {
            try await gitHub.pullRequests(project.fullName, state: state)
        } row: { pr in
            Link(destination: pr.htmlURL) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: pr.mergedAt != nil ? "arrow.triangle.merge" : "arrow.triangle.pull")
                        .foregroundStyle(pr.mergedAt != nil ? Color.purple : pr.state == "open" ? Color.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pr.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text("#\(pr.number) · \(pr.head.ref) → \(pr.base.ref)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if pr.draft == true { StatusChip(text: "Draft", color: .secondary) }
                }
            }
        }
        .id(state)
        .toolbar {
            Picker("State", selection: $state) {
                Text("Open").tag("open")
                Text("Closed").tag("closed")
            }
            .pickerStyle(.segmented)
        }
    }
}

struct IssuesView: View {
    @Dependency(\.gitHub) private var gitHub
    @Environment(AppModel.self) private var model
    var project: Project
    @State private var isWriting = false
    @State private var reloadKey = 0

    var body: some View {
        RemoteList(title: "Issues", empty: "No open issues") {
            try await gitHub.issues(project.fullName)
        } row: { issue in
            Link(destination: issue.htmlURL) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(issue.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text("#\(issue.number)").font(.caption).foregroundStyle(.secondary)
                        ForEach(issue.labels.prefix(3), id: \.name) { label in
                            StatusChip(text: "\(label.name)", color: Color(hex: label.color) ?? .secondary)
                        }
                    }
                }
            }
        }
        .id(reloadKey)
        .toolbar {
            Button("New issue", systemImage: "square.and.pencil") { isWriting = true }
                .disabled(!model.isSignedIn)
        }
        .sheet(isPresented: $isWriting, onDismiss: { reloadKey += 1 }, content: {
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
                if let error { Text(error).foregroundStyle(.orange) }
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
        RemoteList(title: "Actions", empty: "No runs yet") {
            try await gitHub.runs(project.fullName, count: 30)
        } row: { run in
            Link(destination: run.htmlURL) {
                HStack(spacing: 10) {
                    OutcomeIcon(outcome: run.outcome)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(run.displayTitle ?? run.name ?? "Run").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary).lineLimit(2)
                        Text("\(run.name ?? "") #\(run.runNumber) · \(run.headBranch ?? "") · \(run.createdAt?.relative ?? "")")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
        RemoteList(title: "Releases", empty: "No releases") {
            try await gitHub.releases(project.fullName)
        } row: { release in
            Section {
                Link(destination: release.htmlURL) {
                    HStack {
                        Text(release.name?.isEmpty == false ? release.name! : release.tagName)
                            .font(.headline).foregroundStyle(.primary)
                        if release.prerelease { StatusChip(text: "Pre-release", color: .orange) }
                        Spacer()
                        Text(release.publishedAt?.relative ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(release.assets) { asset in
                    if asset.name.lowercased().hasSuffix(".ipa") {
                        Button {
                            install.present(.release(repo: project.fullName, asset: asset))
                        } label: {
                            assetRow(asset, systemImage: "app.badge", detail: "Install")
                        }
                    } else {
                        Link(destination: asset.browserDownloadURL) {
                            assetRow(asset, systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        }
    }

    private func assetRow(
        _ asset: GitHubRelease.Asset, systemImage: String, detail: LocalizedStringKey? = nil
    ) -> some View {
        LabeledContent {
            Text(asset.size.byteCount)
        } label: {
            Label(asset.name, systemImage: systemImage)
            if let detail { Text(detail) }
        }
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
