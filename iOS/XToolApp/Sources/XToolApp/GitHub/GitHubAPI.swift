import Dependencies
import Foundation

struct GitHubError: LocalizedError, Sendable {
    var status: Int
    var message: String

    var errorDescription: String? {
        switch status {
        case 401: "GitHub sign-in has expired. Sign in again in Settings."
        case 403 where message.localizedCaseInsensitiveContains("rate limit"):
            "GitHub's hourly limit is used up. Sign in to GitHub for a higher limit."
        case 404: "Not found on GitHub. If the repo is private, sign in or add a token in Settings."
        default: message.isEmpty ? "GitHub answered \(status)." : message
        }
    }
}

/// GitHub's REST API, signed in with the token from ``GitHubAuth``.
struct GitHubAPI: Sendable {
    static let base = URL(string: "https://api.github.com")!

    var session: URLSession = .shared

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private func request(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        @Dependency(\.gitHubAuth) var auth
        var components = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        // GitHub allows answers to be reused for a minute, which hides what was just pushed.
        request.cachePolicy = .reloadRevalidatingCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token = try await auth.validToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError(status: 0, message: "No answer from GitHub.")
        }
        guard (200..<300).contains(http.statusCode) else {
            struct Message: Decodable { var message: String? }
            let message = (try? JSONDecoder().decode(Message.self, from: data))?.message ?? ""
            throw GitHubError(status: http.statusCode, message: message)
        }
        return (data, http)
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        let (data, _) = try await request("GET", path, query: query)
        return try Self.decoder.decode(T.self, from: data)
    }

    @discardableResult
    func send<T: Decodable>(
        _ method: String,
        _ path: String,
        body: (any Encodable & Sendable)? = nil,
        as type: T.Type = T.self
    ) async throws -> T {
        let (data, _) = try await request(method, path, body: body)
        return try Self.decoder.decode(T.self, from: data)
    }

    /// For calls that answer with no body (204).
    func sendNoContent(_ method: String, _ path: String, body: (any Encodable & Sendable)? = nil) async throws {
        _ = try await request(method, path, body: body)
    }

    func text(_ path: String) async throws -> String {
        let (data, _) = try await request("GET", path)
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Calls the app makes

extension GitHubAPI {
    private static func page(_ count: Int = 50) -> [URLQueryItem] {
        [URLQueryItem(name: "per_page", value: "\(count)")]
    }

    func me() async throws -> GitHubUser {
        try await get("user")
    }

    func myRepos() async throws -> [GitHubRepo] {
        try await get("user/repos", query: [
            URLQueryItem(name: "sort", value: "pushed"),
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member"),
        ])
    }

    func repo(_ link: RepoLink) async throws -> GitHubRepo {
        try await get("repos/\(link.owner)/\(link.name)")
    }

    func repo(_ fullName: String) async throws -> GitHubRepo {
        try await get("repos/\(fullName)")
    }

    /// The languages of a repo's default branch, the most used one first, with their share of the code.
    func languages(_ repo: String) async throws -> [(name: String, share: Double)] {
        let bytes: [String: Int] = try await get("repos/\(repo)/languages")
        let total = Double(max(bytes.values.reduce(0, +), 1))
        return bytes.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, Double($0.value) / total) }
    }

    func searchRepos(_ text: String) async throws -> [GitHubRepo] {
        let result: GitHubRepoSearch = try await get("search/repositories", query: [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "per_page", value: "15"),
        ])
        return result.items
    }

    /// Code search needs a signed-in user.
    func searchCode(_ text: String, in repos: [String]) async throws -> [GitHubCodeSearch.Item] {
        let scope = repos.prefix(5).map { "repo:\($0)" }.joined(separator: " ")
        let result: GitHubCodeSearch = try await get("search/code", query: [
            URLQueryItem(name: "q", value: "\(text) \(scope)"),
            URLQueryItem(name: "per_page", value: "20"),
        ])
        return result.items
    }

    func branches(_ repo: String) async throws -> [GitHubBranch] {
        try await get("repos/\(repo)/branches", query: Self.page(100))
    }

    func contents(_ repo: String, path: String, ref: String) async throws -> [GitHubContent] {
        try await get("repos/\(repo)/contents/\(path)", query: [URLQueryItem(name: "ref", value: ref)])
    }

    func file(_ repo: String, path: String, ref: String) async throws -> GitHubContent {
        try await get("repos/\(repo)/contents/\(path)", query: [URLQueryItem(name: "ref", value: ref)])
    }

    /// A file, if it's there
    func existingFile(_ repo: String, path: String, ref: String) async throws -> GitHubContent? {
        try await orNil { try await file(repo, path: path, ref: ref) }
    }

    func commits(_ repo: String, branch: String) async throws -> [GitHubCommitSummary] {
        try await get("repos/\(repo)/commits", query: [
            URLQueryItem(name: "sha", value: branch),
            URLQueryItem(name: "per_page", value: "50"),
        ])
    }

    /// How many commits lead up to this one, itself included
    func commitCount(_ repo: String, upTo commit: String) async throws -> Int {
        let (data, response) = try await request("GET", "repos/\(repo)/commits", query: [
            URLQueryItem(name: "sha", value: commit),
            URLQueryItem(name: "per_page", value: "1"),
        ])
        // With one commit per page, the last page's number is the count.
        if let link = response.value(forHTTPHeaderField: "Link"),
           let last = link.firstMatch(of: /[?&]page=([0-9]+)[^>]*>; *rel="last"/), let count = Int(last.1) {
            return count
        }
        return try Self.decoder.decode([GitHubCommitSummary].self, from: data).count
    }

    func pullRequests(_ repo: String, state: String = "open") async throws -> [GitHubPullRequest] {
        try await get("repos/\(repo)/pulls", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "50"),
        ])
    }

    /// Issues without pull requests (the API lists both).
    func issues(_ repo: String, state: String = "open") async throws -> [GitHubIssue] {
        let all: [GitHubIssue] = try await get("repos/\(repo)/issues", query: [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "per_page", value: "50"),
        ])
        return all.filter { $0.pullRequest == nil }
    }

    func createIssue(_ repo: String, title: String, body: String) async throws -> GitHubIssue {
        struct Body: Encodable, Sendable { var title: String; var body: String }
        return try await send("POST", "repos/\(repo)/issues", body: Body(title: title, body: body))
    }

    func comment(_ repo: String, issue number: Int, body: String) async throws {
        struct Body: Encodable, Sendable { var body: String }
        struct Answer: Decodable {}
        try await send("POST", "repos/\(repo)/issues/\(number)/comments", body: Body(body: body), as: Answer.self)
    }

    func workflows(_ repo: String) async throws -> [GitHubWorkflow] {
        let list: GitHubWorkflowList = try await get("repos/\(repo)/actions/workflows", query: Self.page(100))
        return list.workflows.filter { $0.state == "active" }
    }

    func runs(_ repo: String, workflow: Int? = nil, branch: String? = nil, count: Int = 20) async throws -> [GitHubRun] {
        var query = Self.page(count)
        if let branch { query.append(URLQueryItem(name: "branch", value: branch)) }
        let path = workflow.map { "repos/\(repo)/actions/workflows/\($0)/runs" } ?? "repos/\(repo)/actions/runs"
        let list: GitHubRunList = try await get(path, query: query)
        return list.workflowRuns
    }

    func run(_ repo: String, id: Int) async throws -> GitHubRun {
        try await get("repos/\(repo)/actions/runs/\(id)")
    }

    func jobs(_ repo: String, run: Int) async throws -> [GitHubJob] {
        let list: GitHubJobList = try await get("repos/\(repo)/actions/runs/\(run)/jobs", query: Self.page(100))
        return list.jobs
    }

    func artifacts(_ repo: String, run: Int) async throws -> [GitHubArtifact] {
        let list: GitHubArtifactList = try await get("repos/\(repo)/actions/runs/\(run)/artifacts")
        return list.artifacts
    }

    /// Starts a workflow that has a `workflow_dispatch` trigger.
    func dispatch(_ repo: String, workflow: Int, ref: String) async throws {
        struct Body: Encodable, Sendable { var ref: String }
        try await sendNoContent("POST", "repos/\(repo)/actions/workflows/\(workflow)/dispatches", body: Body(ref: ref))
    }

    /// Starts a workflow with inputs.
    /// - Returns: Its run. Older servers don't tell.
    func dispatch(
        _ repo: String, workflowFile: String, ref: String, inputs: [String: String]
    ) async throws -> (id: Int, url: URL)? {
        struct Body: Encodable, Sendable {
            var ref: String
            var inputs: [String: String]
            var details = true
            enum CodingKeys: String, CodingKey {
                case ref, inputs
                case details = "return_run_details"
            }
        }
        struct Answer: Decodable {
            var id: Int
            var url: URL
            enum CodingKeys: String, CodingKey {
                case id = "workflow_run_id"
                case url = "html_url"
            }
        }
        let (data, _) = try await request(
            "POST", "repos/\(repo)/actions/workflows/\(workflowFile)/dispatches", body: Body(ref: ref, inputs: inputs)
        )
        return (try? Self.decoder.decode(Answer.self, from: data)).map { ($0.id, $0.url) }
    }

    func runs(_ repo: String, workflowFile: String) async throws -> [GitHubRun] {
        let list: GitHubRunList = try await get(
            "repos/\(repo)/actions/workflows/\(workflowFile)/runs", query: Self.page(10)
        )
        return list.workflowRuns
    }

    func cancel(_ repo: String, run: Int) async throws {
        try await sendNoContent("POST", "repos/\(repo)/actions/runs/\(run)/cancel")
    }

    func rerun(_ repo: String, run: Int) async throws {
        try await sendNoContent("POST", "repos/\(repo)/actions/runs/\(run)/rerun")
    }

    /// The plain-text log of one job. GitHub redirects to a short-lived download link.
    func log(_ repo: String, job: Int) async throws -> String {
        try await text("repos/\(repo)/actions/jobs/\(job)/logs")
    }

    func releases(_ repo: String, count: Int = 20) async throws -> [GitHubRelease] {
        try await get("repos/\(repo)/releases", query: Self.page(count))
    }

    /// The release with this tag, if there's one
    func release(_ repo: String, tag: String) async throws -> GitHubRelease? {
        try await orNil { try await get("repos/\(repo)/releases/tags/\(tag)") }
    }

    /// Deletes a release and its tag.
    func delete(_ release: GitHubRelease, from repo: String) async throws {
        try await sendNoContent("DELETE", "repos/\(repo)/releases/\(release.id)")
        try await sendNoContent("DELETE", "repos/\(repo)/git/refs/tags/\(release.tagName)")
    }

    /// Nil for what GitHub doesn't find
    private func orNil<T>(_ load: () async throws -> T) async throws -> T? {
        do { return try await load() } catch let error as GitHubError where error.status == 404 { return nil }
    }

    /// Downloads a release file into `directory`, keeping its name.
    func download(_ asset: GitHubRelease.Asset, from repo: String, into directory: URL) async throws -> URL {
        let destination = directory.appending(path: asset.name)
        try await download(
            "repos/\(repo)/releases/assets/\(asset.id)", accept: "application/octet-stream", to: destination
        )
        return destination
    }

    /// The commit that a branch is at.
    func newestCommit(_ repo: String, branch: String) async throws -> String {
        struct Answer: Decodable {
            struct Object: Decodable { var sha: String }
            var object: Object
        }
        return try await get("repos/\(repo)/git/ref/heads/\(branch)", as: Answer.self).object.sha
    }

    /// Downloads all files of a commit as a zip.
    func downloadSource(_ repo: String, commit: String, to destination: URL) async throws {
        try await download("repos/\(repo)/zipball/\(commit)", accept: "application/vnd.github+json", to: destination)
    }

    private func download(_ path: String, accept: String, to destination: URL) async throws {
        @Dependency(\.gitHubAuth) var auth
        var request = URLRequest(url: Self.base.appending(path: path))
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let token = try await auth.validToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (file, response) = try await session.download(for: request, delegate: DropTokenOnRedirect())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw GitHubError(status: status, message: "") }
        try FileManager.default.moveItem(at: file, to: destination)
    }

    // MARK: Writing

    /// Makes a new branch at `sha`.
    func createBranch(_ repo: String, name: String, at sha: String) async throws {
        struct Body: Encodable, Sendable { var ref: String; var sha: String }
        struct Answer: Decodable {}
        try await send("POST", "repos/\(repo)/git/refs", body: Body(ref: "refs/heads/\(name)", sha: sha), as: Answer.self)
    }

    /// Commits one file's new text to `branch`. `sha` is the blob being replaced, if there's one.
    func commitFile(
        _ repo: String, path: String, text: String, sha: String?, branch: String, message: String
    ) async throws {
        struct Body: Encodable, Sendable {
            var message: String
            var content: String
            var sha: String?
            var branch: String
        }
        struct Answer: Decodable {}
        try await send(
            "PUT", "repos/\(repo)/contents/\(path)",
            body: Body(message: message, content: Data(text.utf8).base64EncodedString(), sha: sha, branch: branch),
            as: Answer.self
        )
    }

    func openPullRequest(_ repo: String, title: String, head: String, base: String, body: String) async throws -> GitHubPullRequest {
        struct Body: Encodable, Sendable { var title: String; var head: String; var base: String; var body: String }
        return try await send("POST", "repos/\(repo)/pulls", body: Body(title: title, head: head, base: base, body: body))
    }
}

/// GitHub sends downloads on to its storage host, which must not get the GitHub token.
private final class DropTokenOnRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        var request = request
        if request.url?.host() != GitHubAPI.base.host() {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}

extension GitHubAPI: DependencyKey {
    static let liveValue = GitHubAPI()
}

extension DependencyValues {
    var gitHub: GitHubAPI {
        get { self[GitHubAPI.self] }
        set { self[GitHubAPI.self] = newValue }
    }
}
