import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Git repository on a server, read over HTTPS without the `git` program:
/// https://git-scm.com/docs/protocol-v2
struct GitRemote: Sendable {
    struct RequestError: Error, CustomStringConvertible {
        var description: String
    }

    let url: URL

    init(_ location: String) throws {
        var location = location
        // git@github.com:owner/repo.git, ssh://git@github.com/owner/repo.git
        if let match = location.wholeMatch(of: /(?:ssh:\/\/)?git@([^:\/]+)[:\/](.+)/) {
            location = "https://\(match.1)/\(match.2)"
        }
        while location.hasSuffix("/") { location.removeLast() }
        guard let url = URL(string: location), url.scheme == "https", url.host != nil else {
            throw RequestError(description: "\(location): only packages on https servers can be downloaded")
        }
        self.url = url
    }

    /// Branches, tags and `HEAD` with their commits
    func references() throws -> [String: String] {
        let answer = try send(command: "ls-refs", arguments: [
            "peel", "ref-prefix HEAD", "ref-prefix refs/heads/", "ref-prefix refs/tags/",
        ])
        var references: [String: String] = [:]
        for packet in try Self.packets(answer) {
            let words = String(decoding: packet, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard words.count >= 2 else { continue }
            // Tags with a message are objects of their own; "peeled" is their commit.
            let peeled = words.dropFirst(2).first { $0.hasPrefix("peeled:") }?.dropFirst(7)
            references[String(words[1])] = String(peeled ?? words[0])
        }
        return references
    }

    /// Downloads one commit without its history, with its submodules.
    func checkOut(commit: String, to folder: URL) throws {
        let answer = try send(command: "fetch", arguments: ["no-progress", "want \(commit)", "deepen 1", "done"])
        var pack = Data()
        for packet in try Self.packets(answer) {
            switch packet.first {
            case 1: pack += packet.dropFirst()
            case 3: throw RequestError(description: "\(url): \(String(decoding: packet.dropFirst(), as: UTF8.self))")
            default: break // section names, commits without parents, progress
            }
        }
        let submodules = try GitObjects(pack: pack).checkOut(commit: commit, to: folder)
        guard !submodules.isEmpty else { return }
        let modules = try String(contentsOf: folder.appendingPathComponent(".gitmodules"), encoding: .utf8)
        for (path, commit) in submodules {
            guard let location = Self.submodule(path, in: modules) else {
                throw RequestError(description: "\(url): .gitmodules doesn't have \(path)")
            }
            let remote = location.hasPrefix(".")
                ? url.appendingPathComponent(location).standardized.absoluteString : location
            try GitRemote(remote).checkOut(commit: commit, to: folder.appendingPathComponent(path))
        }
    }

    static func submodule(_ path: String, in modules: String) -> String? {
        var values: [String: String] = [:]
        for line in (modules + "\n[").split(separator: "\n") {
            if line.hasPrefix("[") {
                if values["path"] == path { return values["url"] }
                values = [:]
            } else if let equals = line.firstIndex(of: "=") {
                values[line[..<equals].trimmingCharacters(in: .whitespaces)]
                    = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func send(command: String, arguments: [String]) throws -> Data {
        func packet(_ text: String) -> String { String(format: "%04x", text.utf8.count + 5) + text + "\n" }
        let body = packet("command=\(command)") + "0001" + arguments.map(packet).joined() + "0000"
        var request = URLRequest(url: url.appendingPathComponent("git-upload-pack"))
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.setValue("version=2", forHTTPHeaderField: "Git-Protocol")
        request.setValue("application/x-git-upload-pack-request", forHTTPHeaderField: "Content-Type")
        request.setValue("git/2.0 (xtool)", forHTTPHeaderField: "User-Agent")
        // For each part of the answer, not for all of it
        request.timeoutInterval = 30
        let activity = PackageUsage.current?.begin("asking \(url) for its \(command == "fetch" ? "files" : "versions")")
        defer { activity?.end() }
        // SwiftPM asks for tags and files without `await`, on queues of its own.
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Data, Error> = .success(Data())
        let task = URLSession.shared.dataTask(with: request) { [url] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error {
                result = .failure(error)
            } else if status == 200 {
                result = .success(data ?? Data())
            } else {
                let isPrivate = [401, 403, 404].contains(status)
                result = .failure(RequestError(
                    description: "\(url): HTTP \(status)" + (isPrivate ? " (it's private or doesn't exist)" : "")
                ))
            }
            done.signal()
        }
        task.resume()
        while done.wait(timeout: .now() + .milliseconds(500)) == .timedOut {
            if Task.isCancelled { task.cancel() }
        }
        try Task.checkCancellation()
        return try result.get()
    }

    private static func packets(_ data: Data) throws -> [Data] {
        var packets: [Data] = []
        var rest = data[...]
        while rest.count >= 4 {
            guard let length = Int(String(decoding: rest.prefix(4), as: UTF8.self), radix: 16), length <= rest.count else {
                throw RequestError(description: "the server's answer can't be read")
            }
            // 0 to 3 are separators.
            if length > 4 { packets.append(Data(rest.dropFirst(4).prefix(length - 4))) }
            rest = rest.dropFirst(max(length, 4))
        }
        if let error = packets.first(where: { $0.starts(with: Data("ERR ".utf8)) }) {
            throw RequestError(description: String(decoding: error.dropFirst(4), as: UTF8.self))
        }
        return packets
    }
}
