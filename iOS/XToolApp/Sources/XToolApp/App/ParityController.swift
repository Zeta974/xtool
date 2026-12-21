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
        case release(repo: String, tag: String, asset: GitHubRelease.Asset)

        var title: String {
            switch self {
            case .file(let url): url.lastPathComponent
            case .release(_, _, let asset): asset.name
            }
        }

        var subtitle: String? {
            switch self {
            case .file: nil
            case .release(let repo, let tag, _): "\(repo) · \(tag)"
            }
        }
    }

    private(set) var inputs: [Side: Input] = [:]
    private(set) var report: ParityReport?
    private(set) var status: String?
    var error: String?

    @ObservationIgnored @Dependency(\.parity) private var client
    @ObservationIgnored @Dependency(\.gitHub) private var gitHub
    @ObservationIgnored private var task: Task<Void, Never>?
    /// So that comparing again doesn't download again.
    @ObservationIgnored private var downloads: [Side: (Input, URL)] = [:]

    var isWorking: Bool { status != nil }
    var canCompare: Bool { inputs[.xcode] != nil && inputs[.xtool] != nil && !isWorking }

    func choose(_ input: Input, for side: Side) {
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
