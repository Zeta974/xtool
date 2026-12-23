import Foundation

/// A GitHub repository named by a link the user pasted.
///
/// Accepts `https://github.com/owner/repo`, links into a repo (`/tree/branch/...`, `/pull/3`),
/// `.git` clone URLs, `git@github.com:owner/repo.git`, `github.com/owner/repo` and `owner/repo`.
struct RepoLink: Hashable, Sendable {
    var owner: String
    var name: String
    /// The branch named in a `/tree/<branch>` link, if any.
    var branch: String?

    var fullName: String { "\(owner)/\(name)" }

    init(owner: String, name: String, branch: String? = nil) {
        self.owner = owner
        self.name = name
        self.branch = branch
    }

    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("git@github.com:") {
            text = "https://github.com/" + text.dropFirst("git@github.com:".count)
        }
        let parts: [Substring]
        if text.contains("://") {
            guard let url = URL(string: text),
                  let host = url.host()?.lowercased(),
                  host == "github.com" || host == "www.github.com"
            else { return nil }
            parts = url.path().split(separator: "/")
        } else if text.lowercased().hasPrefix("github.com/") || text.lowercased().hasPrefix("www.github.com/") {
            parts = Array(text.split(separator: "/").dropFirst())
        } else {
            parts = text.split(separator: "/")
            guard parts.count == 2 else { return nil }
        }
        guard parts.count >= 2 else { return nil }
        var name = String(parts[1])
        if name.hasSuffix(".git") { name.removeLast(4) }
        let owner = String(parts[0])
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !owner.isEmpty, !name.isEmpty,
              owner.unicodeScalars.allSatisfy(allowed.contains),
              name.unicodeScalars.allSatisfy(allowed.contains)
        else { return nil }
        self.owner = owner
        self.name = name
        if parts.count >= 4, parts[2] == "tree" {
            branch = parts[3...].joined(separator: "/").removingPercentEncoding
        }
    }
}
