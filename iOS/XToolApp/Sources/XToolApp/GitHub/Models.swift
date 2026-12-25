import Foundation

// The parts of GitHub's REST API responses the app reads.

struct GitHubUser: Codable, Hashable, Sendable {
    var login: String
    var name: String?
    var avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case login, name
        case avatarURL = "avatar_url"
    }
}

struct GitHubRepo: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var fullName: String
    var owner: GitHubUser
    var isPrivate: Bool
    var description: String?
    var defaultBranch: String
    var size: Int?
    var stargazersCount: Int?
    var language: String?
    var htmlURL: URL
    var pushedAt: Date?
    var forksCount: Int?
    var topics: [String]?
    var license: License?
    var archived: Bool?
    /// What it was forked from. Only there when a single repo is fetched.
    var parent: Parent?
    /// What the signed-in user can do with it
    var permissions: Permissions?

    struct Permissions: Codable, Hashable, Sendable {
        var push: Bool?
    }

    struct License: Codable, Hashable, Sendable {
        var name: String?
        var spdxID: String?
        enum CodingKeys: String, CodingKey {
            case name
            case spdxID = "spdx_id"
        }
    }

    struct Parent: Codable, Hashable, Sendable {
        var fullName: String
        var htmlURL: URL
        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case htmlURL = "html_url"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description, size, language, topics, license, archived, parent, permissions
        case forksCount = "forks_count"
        case fullName = "full_name"
        case isPrivate = "private"
        case defaultBranch = "default_branch"
        case stargazersCount = "stargazers_count"
        case htmlURL = "html_url"
        case pushedAt = "pushed_at"
    }
}

struct GitHubRepoSearch: Codable, Sendable {
    var items: [GitHubRepo]
}

struct GitHubBranch: Codable, Hashable, Sendable, Identifiable {
    struct Commit: Codable, Hashable, Sendable { var sha: String }
    var name: String
    var commit: Commit
    var id: String { name }
}

struct GitHubContent: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var path: String
    var sha: String
    var size: Int?
    var type: String
    /// Base64, only set when a single file is fetched.
    var content: String?
    var encoding: String?
    var id: String { path }
    var isDirectory: Bool { type == "dir" }

    var decodedText: String? {
        guard encoding == "base64", let content else { return nil }
        let cleaned = content.replacingOccurrences(of: "\n", with: "")
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct GitHubLabel: Codable, Hashable, Sendable {
    var name: String
    var color: String?
}

struct GitHubIssue: Codable, Hashable, Sendable, Identifiable {
    struct PullRequestLink: Codable, Hashable, Sendable { var url: URL? }
    var id: Int
    var number: Int
    var title: String
    var state: String
    var user: GitHubUser?
    var labels: [GitHubLabel]
    var comments: Int?
    var htmlURL: URL
    var updatedAt: Date?
    var body: String?
    /// Set when the issue is really a pull request (the issues API lists both).
    var pullRequest: PullRequestLink?

    enum CodingKeys: String, CodingKey {
        case id, number, title, state, user, labels, comments, body
        case htmlURL = "html_url"
        case updatedAt = "updated_at"
        case pullRequest = "pull_request"
    }
}

struct GitHubPullRequest: Codable, Hashable, Sendable, Identifiable {
    struct Ref: Codable, Hashable, Sendable {
        var ref: String
        var sha: String
    }
    var id: Int
    var number: Int
    var title: String
    var state: String
    var draft: Bool?
    var user: GitHubUser?
    var head: Ref
    var base: Ref
    var htmlURL: URL
    var updatedAt: Date?
    var body: String?
    var mergedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, number, title, state, draft, user, head, base, body
        case htmlURL = "html_url"
        case updatedAt = "updated_at"
        case mergedAt = "merged_at"
    }
}

struct GitHubWorkflow: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var path: String
    var state: String
}

struct GitHubWorkflowList: Codable, Sendable {
    var workflows: [GitHubWorkflow]
}

struct GitHubRun: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String?
    var displayTitle: String?
    var headBranch: String?
    var headSha: String
    var event: String
    var status: String?
    var conclusion: String?
    var workflowID: Int
    var runNumber: Int
    var htmlURL: URL
    var createdAt: Date?
    var updatedAt: Date?
    var runStartedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, event, status, conclusion
        case displayTitle = "display_title"
        case headBranch = "head_branch"
        case headSha = "head_sha"
        case workflowID = "workflow_id"
        case runNumber = "run_number"
        case htmlURL = "html_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case runStartedAt = "run_started_at"
    }

    var isRunning: Bool { status != "completed" }
    var outcome: Outcome { Outcome(status: status, conclusion: conclusion) }
}

struct GitHubRunList: Codable, Sendable {
    var workflowRuns: [GitHubRun]
    enum CodingKeys: String, CodingKey { case workflowRuns = "workflow_runs" }
}

struct GitHubJob: Codable, Hashable, Sendable, Identifiable {
    struct Step: Codable, Hashable, Sendable, Identifiable {
        var name: String
        var status: String
        var conclusion: String?
        var number: Int
        var startedAt: Date?
        var completedAt: Date?
        var id: Int { number }
        var outcome: Outcome { Outcome(status: status, conclusion: conclusion) }

        enum CodingKeys: String, CodingKey {
            case name, status, conclusion, number
            case startedAt = "started_at"
            case completedAt = "completed_at"
        }
    }
    var id: Int
    var name: String
    var status: String
    var conclusion: String?
    var steps: [Step]?
    var startedAt: Date?
    var completedAt: Date?
    var outcome: Outcome { Outcome(status: status, conclusion: conclusion) }

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }
}

struct GitHubJobList: Codable, Sendable {
    var jobs: [GitHubJob]
}

struct GitHubArtifact: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var sizeInBytes: Int
    var expired: Bool
    enum CodingKeys: String, CodingKey {
        case id, name, expired
        case sizeInBytes = "size_in_bytes"
    }
}

struct GitHubArtifactList: Codable, Sendable {
    var artifacts: [GitHubArtifact]
}

struct GitHubRelease: Codable, Hashable, Sendable, Identifiable {
    struct Asset: Codable, Hashable, Sendable, Identifiable {
        var id: Int
        var name: String
        var size: Int
        var browserDownloadURL: URL
        enum CodingKeys: String, CodingKey {
            case id, name, size
            case browserDownloadURL = "browser_download_url"
        }
    }
    var id: Int
    var name: String?
    var tagName: String
    var prerelease: Bool
    var draft: Bool
    var publishedAt: Date?
    var htmlURL: URL
    var assets: [Asset]
    enum CodingKeys: String, CodingKey {
        case id, name, prerelease, draft, assets
        case tagName = "tag_name"
        case publishedAt = "published_at"
        case htmlURL = "html_url"
    }
}

struct GitHubCommitSummary: Codable, Hashable, Sendable, Identifiable {
    struct Details: Codable, Hashable, Sendable {
        struct Person: Codable, Hashable, Sendable {
            var name: String?
            var date: Date?
        }
        struct Verification: Codable, Hashable, Sendable { var verified: Bool }
        var message: String
        var author: Person?
        var verification: Verification?
    }
    /// GitHub leaves its fields out for people without an account.
    struct Author: Codable, Hashable, Sendable {
        var login: String?
        var avatarURL: URL?
        enum CodingKeys: String, CodingKey {
            case login
            case avatarURL = "avatar_url"
        }
    }
    struct Parent: Codable, Hashable, Sendable { var sha: String }
    var sha: String
    var commit: Details
    var author: Author?
    var parents: [Parent]?
    var htmlURL: URL
    var id: String { sha }
    var isMerge: Bool { (parents?.count ?? 0) > 1 }
    var authorName: String { author?.login ?? commit.author?.name ?? "" }
    enum CodingKeys: String, CodingKey {
        case sha, commit, author, parents
        case htmlURL = "html_url"
    }
}

struct GitHubCodeSearch: Codable, Sendable {
    struct Item: Codable, Hashable, Sendable, Identifiable {
        var name: String
        var path: String
        var sha: String
        var repository: GitHubRepo
        var id: String { repository.fullName + "/" + path }
    }
    var items: [Item]
}

/// The state of a run, job or step, folded into what the UI shows.
enum Outcome: Hashable, Sendable {
    case queued, running, success, failure, cancelled, skipped

    init(status: String?, conclusion: String?) {
        switch status {
        case "completed":
            switch conclusion {
            case "success": self = .success
            case "cancelled": self = .cancelled
            case "skipped", "neutral": self = .skipped
            default: self = .failure
            }
        case "in_progress": self = .running
        default: self = .queued
        }
    }
}
