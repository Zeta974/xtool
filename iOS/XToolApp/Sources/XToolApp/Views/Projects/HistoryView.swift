import Dependencies
import SwiftUI

struct HistoryView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    @State private var branch: String
    @State private var branches: [GitHubBranch] = []
    @State private var author: String?
    @State private var authors: [String] = []

    init(project: Project) {
        self.project = project
        _branch = State(initialValue: project.branch)
    }

    var body: some View {
        RemoteList(title: "Commits", empty: "No commits", octicon: .gitCommit, key: branch) {
            let commits = try await gitHub.commits(project.fullName, branch: branch)
            authors = Set(commits.map(\.authorName)).sorted()
            return commits
        } rows: { commits in
            ForEach(Self.days(commits.filter { author == nil || $0.authorName == author })) { day in
                Section(day.title) {
                    ForEach(day.commits) { CommitRow(commit: $0) }
                }
            }
        }
        .safeAreaBar(edge: .top) {
            ChipBar {
                ChipMenu(
                    title: "Branch", selection: $branch,
                    options: Set(branches.map(\.name) + [branch]).sorted().map { ChipOption($0, $0) },
                    octicon: .gitBranch
                )
                ChipMenu(
                    title: "Author", selection: $author,
                    options: [ChipOption<String?>(nil, String(localized: "Everyone"))]
                        + authors.map { ChipOption<String?>($0, $0) },
                    octicon: .person, neutral: .some(nil)
                )
            }
        }
        .onChange(of: branch) { author = nil }
        .task { branches = (try? await gitHub.branches(project.fullName)) ?? [] }
    }

    private struct Day: Identifiable {
        var id: Date
        var commits: [GitHubCommitSummary]

        var title: String {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.doesRelativeDateFormatting = true
            return formatter.string(from: id)
        }
    }

    /// Keeps GitHub's order, which isn't always the order of the dates.
    private static func days(_ commits: [GitHubCommitSummary]) -> [Day] {
        var days: [Day] = []
        for commit in commits {
            let date = Calendar.current.startOfDay(for: commit.commit.author?.date ?? .distantPast)
            if let index = days.firstIndex(where: { $0.id == date }) {
                days[index].commits.append(commit)
            } else {
                days.append(Day(id: date, commits: [commit]))
            }
        }
        return days
    }
}

private struct CommitRow: View {
    var commit: GitHubCommitSummary

    var body: some View {
        PageLink(url: commit.htmlURL) {
            HStack(alignment: .top, spacing: 10) {
                Image(octicon: commit.isMerge ? .gitMerge : .gitCommit, size: 17)
                    .foregroundStyle(commit.isMerge ? Primer.done : Primer.success)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.styled(commit.commit.message.components(separatedBy: "\n").first ?? ""))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Avatar(url: commit.author?.avatarURL)
                        Text("\(commit.authorName) · \(commit.commit.author?.date?.relative ?? "")")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if commit.commit.verification?.verified == true {
                            Image(octicon: .verified, size: 14)
                                .foregroundStyle(Primer.success)
                                .accessibilityLabel("Verified")
                        }
                        Text(commit.sha.prefix(7))
                            .font(.caption.monospaced())
                            .foregroundStyle(Primer.accent)
                    }
                    .font(.caption)
                }
            }
        }
    }

    /// Numbers of pull requests and issues in blue, as on GitHub.
    private static func styled(_ message: String) -> AttributedString {
        var text = AttributedString(message)
        for match in message.matches(of: /#[0-9]+/) {
            if let range = Range(match.range, in: text) { text[range].foregroundColor = Primer.accent }
        }
        return text
    }
}
