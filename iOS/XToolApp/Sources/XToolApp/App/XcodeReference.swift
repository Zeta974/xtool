import Foundation

/// The name of a build made with real Xcode. They're kept as releases named
/// "xcode-ref-<project>-<commit>-debug-xcode26.3".
struct XcodeReference: Hashable {
    static let asset = "reference-app.zip"

    /// The repo's name, and what else it takes to tell its apps apart
    var project: String
    /// Its first 12 digits
    var commit: String
    var configuration: String?
    var xcode: String?

    init?(tag: String) {
        let pattern = /xcode-ref-(.+)-([0-9a-f]{12})(?:-([a-z]+))?(?:-xcode([0-9.]+))?/
        guard let match = tag.lowercased().wholeMatch(of: pattern) else { return nil }
        project = String(match.1)
        commit = String(match.2)
        configuration = match.3.map(String.init)
        xcode = match.4.map(String.init)
    }

    /// Best a build with the same Xcode, since another one's differs in many places. Of those the
    /// build of the same commit, or else the newest one.
    static func find(in releases: [GitHubRelease], for plan: XcodeBuildPlan) -> (GitHubRelease, GitHubRelease.Asset)? {
        let known = releases.compactMap { release -> (XcodeReference, GitHubRelease, GitHubRelease.Asset)? in
            guard let reference = XcodeReference(tag: release.tagName),
                  reference.configuration == plan.configuration.lowercased(),
                  let asset = release.assets.first(where: { $0.name == Self.asset })
            else { return nil }
            return (reference, release, asset)
        }
        for name in plan.names {
            let fitting = known.filter { $0.0.project == name }
            let sameXcode = fitting.filter { $0.0.xcode == plan.xcode }
            let best = sameXcode.isEmpty ? fitting : sameXcode
            let found = best.first { $0.0.commit == plan.shortCommit }
                ?? best.max { ($0.1.publishedAt ?? .distantPast) < ($1.1.publishedAt ?? .distantPast) }
            if let found { return (found.1, found.2) }
        }
        return nil
    }
}

/// What real Xcode has to build to match a build of xtool's.
struct XcodeBuildPlan: Codable, Hashable, Sendable {
    /// owner/name
    var repo: String
    var isPrivate: Bool
    /// A path in the repo, if it's known
    var projectFile: String?
    /// The app, if the project has several
    var target: String?
    var commit: String
    var configuration: String
    var xcode: String

    var shortCommit: String { String(commit.lowercased().prefix(12)) }

    /// Xcode can't build an app from a Package.swift, only xtool can.
    var isPossible: Bool { projectFile.map { !$0.hasSuffix("Package.swift") } ?? true }

    /// What the build can be called, the most exact name first
    var names: [String] {
        let name = repo.split(separator: "/").last.map(String.init) ?? repo
        let folder = projectFile?.split(separator: "/").dropLast().last.map(String.init)
        let exact = [name, folder, target].compactMap(\.self)
        var names: [String] = []
        for count in (1...exact.count).reversed() {
            names.append(Self.tagName(exact.prefix(count).joined(separator: "-")))
        }
        return names
    }

    private static func tagName(_ text: String) -> String {
        String(text.lowercased().map { character in
            character.isASCII && (character.isLetter || character.isNumber || "-_.".contains(character)) ? character : "-"
        })
    }

    var tag: String { "xcode-ref-\(names[0])-\(shortCommit)-\(configuration.lowercased())-xcode\(xcode)" }

    var title: String {
        let name = repo.split(separator: "/").last.map(String.init) ?? repo
        return [target ?? name, configuration, "Xcode \(xcode)", String(commit.prefix(7))].joined(separator: " · ")
    }

    var inputs: [String: String] {
        [
            "repository": repo, "commit": commit, "project": projectFile ?? "", "scheme": target ?? "",
            "configuration": configuration, "xcode": xcode, "tag": tag, "title": title,
        ]
    }
}
