import Dependencies
import SwiftUI

/// Browses a folder of the project's branch.
struct FilesView: View {
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    var path: String

    @State private var items: [GitHubContent] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await load() }
            }
            ForEach(items) { item in
                NavigationLink {
                    if item.isDirectory {
                        FilesView(project: project, path: item.path)
                    } else {
                        FileView(project: project, path: item.path)
                    }
                } label: {
                    LabeledContent {
                        if let size = item.size, !item.isDirectory { Text(size.byteCount) }
                    } label: {
                        Label { Text(item.name) } icon: { FileIcon(name: item.name, isDirectory: item.isDirectory) }
                    }
                }
            }
        }
        .overlay { if isLoading && items.isEmpty { ProgressView() } }
        .navigationTitle(path.isEmpty ? project.name : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await gitHub.contents(project.fullName, path: path, ref: project.branch)
                .sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Folders in GitHub's blue, Swift files with Swift's own logo.
struct FileIcon: View {
    var name: String
    var isDirectory = false

    var body: some View {
        if isDirectory {
            Image(octicon: .fileDirectoryFill).foregroundStyle(Primer.accent)
        } else if fileExtension == "swift" {
            Image(systemName: "swift").foregroundStyle(Color(language: "Swift"))
        } else {
            Image(octicon: octicon).foregroundStyle(Primer.muted)
        }
    }

    private var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    private var octicon: Octicon {
        switch fileExtension {
        case "png", "jpg", "jpeg", "heic", "pdf", "svg": .image
        case "md": .markdown
        case "plist", "json", "yml", "yaml", "xcconfig", "metal", "c", "h", "m", "mm", "cpp", "sh", "py", "js": .fileCode
        case "storyboard", "xib": .browser
        default: .file
        }
    }
}

/// Shows one file's text, with an Edit button that commits back to GitHub.
struct FileView: View {
    @Dependency(\.gitHub) private var gitHub
    @Environment(AppModel.self) private var model
    var project: Project
    var path: String

    @State private var file: GitHubContent?
    @State private var text: String?
    @State private var error: String?
    @State private var isEditing = false

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            if let text {
                Text(text)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else if let error {
                ErrorRow(message: error) { await load() }.padding()
            } else if file != nil {
                EmptyState(
                    "Can't show this file", octicon: .file, message: "It isn't text, or it's larger than 1 MB."
                )
            } else {
                ProgressView().padding(40)
            }
        }
        .defaultScrollAnchor(text == nil ? .center : .topLeading, for: .alignment)
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if text != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isEditing = true }
                        .disabled(!model.isSignedIn)
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let file, let text {
                EditFileView(project: project, file: file, original: text) { await load() }
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            let file = try await gitHub.file(project.fullName, path: path, ref: project.branch)
            self.file = file
            text = file.decodedText
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Edit a file, then commit it to the branch or to a new branch with a pull request.
struct EditFileView: View {
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.gitHub) private var gitHub
    var project: Project
    var file: GitHubContent
    var original: String
    var saved: () async -> Void

    @State private var text = ""
    @State private var isCommitting = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 8)
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Commit") { isCommitting = true }
                            .disabled(text == original)
                    }
                }
                .navigationDestination(isPresented: $isCommitting) {
                    CommitView(project: project, file: file, original: original, text: text) {
                        await saved()
                        dismiss()
                    }
                }
        }
        .onAppear { text = original }
    }
}

struct CommitView: View {
    @Dependency(\.gitHub) private var gitHub
    @Environment(\.openURL) private var openURL
    var project: Project
    var file: GitHubContent
    var original: String
    var text: String
    var done: () async -> Void

    @State private var message = ""
    @State private var newBranch = true
    @State private var branchName = ""
    @State private var openPR = true
    @State private var isWorking = false
    @State private var error: String?

    private var diff: [DiffLine] { DiffLine.lines(from: original, to: text) }

    var body: some View {
        Form {
            Section {
                ForEach(diff.prefix(80)) { line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .listRowBackground(line.kind.color)
                }
            } header: {
                Text(file.path)
            }
            Section("Message") {
                TextField("What changed", text: $message, axis: .vertical)
                    .lineLimit(2...4)
            }
            Section {
                Toggle("New branch", isOn: $newBranch)
                if newBranch {
                    TextField("Branch name", text: $branchName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("Open a pull request to \(project.branch)", isOn: $openPR)
                } else {
                    LabeledContent("Branch", value: project.branch)
                }
            }
            if let error {
                Section { Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention) }
            }
            Section {
                Button {
                    Task { await commit() }
                } label: {
                    HStack {
                        Spacer()
                        if isWorking { ProgressView() } else {
                            Text(newBranch && openPR ? "Commit, push and open PR" : "Commit and push").fontWeight(.semibold)
                        }
                        Spacer()
                    }
                }
                .disabled(message.isEmpty || (newBranch && branchName.isEmpty) || isWorking)
            }
        }
        .navigationTitle("Commit")
        .onAppear {
            if branchName.isEmpty {
                let stem = ((file.name as NSString).deletingPathExtension).lowercased()
                branchName = "edit/\(stem)-\(Int(Date().timeIntervalSince1970) % 100_000)"
            }
        }
    }

    private func commit() async {
        isWorking = true
        defer { isWorking = false }
        let repo = project.fullName
        do {
            var target = project.branch
            if newBranch {
                let base = try await gitHub.branches(repo).first { $0.name == project.branch }
                guard let base else { throw GitHubError(status: 404, message: "Branch \(project.branch) not found.") }
                try await gitHub.createBranch(repo, name: branchName, at: base.commit.sha)
                target = branchName
            }
            try await gitHub.commitFile(repo, path: file.path, text: text, sha: file.sha, branch: target, message: message)
            if newBranch && openPR {
                let pr = try await gitHub.openPullRequest(
                    repo, title: message, head: branchName, base: project.branch,
                    body: "Edited \(file.path) in the xtool app."
                )
                openURL(pr.htmlURL)
            }
            await done()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A line-by-line diff (longest common subsequence), enough for small edits.
struct DiffLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case same, added, removed
        var color: Color? {
            switch self {
            case .same: nil
            case .added: Primer.success.opacity(0.15)
            case .removed: Primer.danger.opacity(0.15)
            }
        }
    }
    var id: Int
    var kind: Kind
    var text: String

    static func lines(from old: String, to new: String) -> [DiffLine] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        // Files too big for a table: show only the new text as changed.
        guard a.count * b.count < 4_000_000 else {
            return b.enumerated().map { DiffLine(id: $0.offset, kind: .added, text: "+ " + $0.element) }
        }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var result: [DiffLine] = []
        var i = 0, j = 0
        func add(_ kind: Kind, _ text: String) {
            let prefix = kind == .added ? "+ " : kind == .removed ? "- " : "  "
            result.append(DiffLine(id: result.count, kind: kind, text: prefix + text))
        }
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                add(.same, a[i]); i += 1; j += 1
            } else if j < b.count, i == a.count || table[i][j + 1] >= table[i + 1][j] {
                add(.added, b[j]); j += 1
            } else {
                add(.removed, a[i]); i += 1
            }
        }
        // Keep two lines of context around changes.
        let changed = Set(result.indices.filter { result[$0].kind != .same })
        return result.enumerated().filter { index, _ in
            (index - 2...index + 2).contains { changed.contains($0) }
        }.map(\.element)
    }
}
