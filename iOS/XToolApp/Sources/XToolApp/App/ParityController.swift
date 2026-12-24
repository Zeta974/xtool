import Dependencies
import Foundation
import Observation

/// Holds the two builds to compare and the last report.
@MainActor
@Observable
final class ParityController {
    enum Side: Hashable { case xcode, xtool }

    enum Input: Hashable {
        /// A file picked in Files, copied into the app.
        case file(URL)
        /// The last build of a project on this iPhone
        case built(BuiltApp, repo: String)
        case release(repo: String, tag: String, asset: GitHubRelease.Asset)

        var title: String {
            switch self {
            case .file(let url): url.lastPathComponent
            case .built(let app, _): app.url.lastPathComponent
            case .release(_, _, let asset): asset.name
            }
        }

        var subtitle: String? {
            switch self {
            case .file: nil
            case .built(let app, let repo): [repo, app.commit.map { String($0.prefix(7)) }].compactMap(\.self).joined(separator: " · ")
            case .release(let repo, let tag, _): "\(repo) · \(tag)"
            }
        }
    }

    private(set) var inputs: [Side: Input] = [:]
    private(set) var report: ParityReport?
    private(set) var status: String?
    var error: String?
    /// The last build of the Build tab's project, to choose again after something else
    private(set) var built: Input?
    /// Sides that the person chose something for. The others follow the last build.
    @ObservationIgnored private var chosen: Set<Side> = []

    @ObservationIgnored @Dependency(\.parity) private var client
    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored private var task: Task<Void, Never>?
    /// So that comparing again doesn't download again.
    @ObservationIgnored private var downloads: [Side: (Input, URL)] = [:]

    var isWorking: Bool { status != nil }
    var canCompare: Bool { inputs[.xcode] != nil && inputs[.xtool] != nil && !isWorking }

    /// Compares the last build with Xcode's build of the same project, unless the person chose something else.
    func follow(_ project: Project, configuration: BuildRequest.Configuration, among projects: [Project]) async {
        @Dependency(\.buildEngine) var engine
        guard !isWorking, let app = await engine.builtApp(project) else { return }
        let built = Input.built(app, repo: project.fullName)
        self.built = built
        if !chosen.contains(.xtool), inputs[.xtool] != built { set(built, for: .xtool) }

        guard !chosen.contains(.xcode) else { return }
        let xcode = Self.xcodeVersion(of: app.url)
        // Xcode's builds are often kept in a repo of their own.
        var repos = [project.fullName, "\(project.owner)/xtool-android-port"]
        for other in projects where !repos.contains(other.fullName) { repos.append(other.fullName) }
        for repo in repos {
            guard let releases = try? await gitHub.releases(repo), !Task.isCancelled else { continue }
            let found = XcodeReference.find(
                in: releases, project: project.name, commit: app.commit, configuration: configuration.rawValue,
                xcode: xcode
            )
            guard let (release, asset) = found else { continue }
            let input = Input.release(repo: repo, tag: release.tagName, asset: asset)
            if !isWorking, !chosen.contains(.xcode), inputs[.xcode] != input { set(input, for: .xcode) }
            return
        }
    }

    /// The Xcode whose SDK an app was built with, such as "26.3"
    private static func xcodeVersion(of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appending(path: "Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = (info["DTXcode"] as? String).flatMap(Int.init)
        else { return nil }
        // 2630 is 26.3, and 1641 is 16.4.1.
        let patch = version % 10
        return "\(version / 100).\(version / 10 % 10)" + (patch == 0 ? "" : ".\(patch)")
    }

    /// Whether Xcode's build is from other code than the last one here, as far as its name tells.
    var hasOtherCode: Bool {
        guard case .built(let app, _) = inputs[.xtool], let commit = app.commit,
              case .release(_, let tag, _) = inputs[.xcode], tag.hasPrefix(XcodeReference.prefix)
        else { return false }
        return !tag.contains(commit.prefix(12))
    }

    func choose(_ input: Input, for side: Side) {
        if input == built { chosen.remove(side) } else { chosen.insert(side) }
        set(input, for: side)
    }

    private func set(_ input: Input, for side: Side) {
        inputs[side] = input
        report = nil
        error = nil
    }

    func chooseFile(_ url: URL, for side: Side) {
        do {
            let copy = try Self.emptyDirectory(for: side).appending(path: url.lastPathComponent)
            try url.readingSecurityScoped { try FileManager.default.copyItem(at: $0, to: copy) }
            choose(.file(copy), for: side)
        } catch {
            self.error = error.userMessage
        }
    }

    func compare() {
        guard canCompare, let xcode = inputs[.xcode], let xtool = inputs[.xtool] else { return }
        report = nil
        error = nil
        status = String(localized: "Starting…")
        task = Task {
            do {
                let reference = try await file(for: xcode, side: .xcode)
                let candidate = try await file(for: xtool, side: .xtool)
                status = String(localized: "Comparing every file…")
                report = try await client.compare(reference, candidate)
            } catch {
                if !Task.isCancelled { self.error = error.userMessage }
            }
            status = nil
            task = nil
        }
    }

    func stop() { task?.cancel() }

    private func file(for input: Input, side: Side) async throws -> URL {
        switch input {
        case .file(let url):
            return url
        case .built(let app, _):
            return app.url
        case .release(let repo, _, let asset):
            if let (previous, url) = downloads[side], previous == input,
               FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            status = String(localized: "Downloading \(asset.name)…")
            let url = try await gitHub.download(asset, from: repo, into: Self.emptyDirectory(for: side))
            downloads[side] = (input, url)
            return url
        }
    }

    private static func emptyDirectory(for side: Side) throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: side == .xcode ? "parity-xcode" : "parity-xtool")
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Xcode's builds that the "xcode-reference" workflow publishes, as releases named
/// "xcode-ref-<project>-<commit>-debug-xcode26.3".
enum XcodeReference {
    static let prefix = "xcode-ref-"

    /// Best a build with the same Xcode, since another one's differs in many places. Of those the
    /// build of the same commit, or else the newest one.
    static func find(
        in releases: [GitHubRelease], project: String, commit: String?, configuration: String, xcode: String?
    ) -> (GitHubRelease, GitHubRelease.Asset)? {
        let start = "\(prefix)\(project)-".lowercased()
        let fitting = releases.compactMap { release -> (GitHubRelease, GitHubRelease.Asset)? in
            let tag = release.tagName.lowercased()
            guard tag.hasPrefix(start), tag.contains("-\(configuration.lowercased())"),
                  let asset = release.assets.first(where: { $0.name == "reference-app.zip" })
            else { return nil }
            return (release, asset)
        }
        let sameXcode = fitting.filter { release, _ in xcode.map { release.tagName.hasSuffix("-xcode\($0)") } ?? false }
        let best = sameXcode.isEmpty ? fitting : sameXcode
        return best.first { release, _ in commit.map { release.tagName.contains($0.prefix(12)) } ?? false }
            ?? best.max { ($0.0.publishedAt ?? .distantPast) < ($1.0.publishedAt ?? .distantPast) }
    }
}
