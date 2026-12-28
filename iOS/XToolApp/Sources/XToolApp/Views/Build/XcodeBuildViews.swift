import Dependencies
import SwiftUI
import UIKit

/// Starts a build with real Xcode on GitHub, and says what it costs first.
struct XcodeBuildSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(ParityController.self) private var parity
    @Dependency(\.gitHub) private var gitHub

    @State var plan: XcodeBuildPlan
    @State private var repoName: String?
    @State private var repo: GitHubRepo?
    @State private var hasWorkflow = true
    @State private var error: String?
    @State private var isSigningIn = false

    /// The ones on GitHub's Macs, and the one whose SDK this build used
    private var versions: [String] {
        let known = ["26.6", "26.5", "26.4", "26.3", "26.2", "26.1", "26.0"]
        return known.contains(plan.xcode) ? known : [plan.xcode] + known
    }

    private var isOtherRepo: Bool { repo.map { $0.fullName.lowercased() != plan.repo.lowercased() } ?? false }

    /// Why it can't run in the repo that was picked
    private var obstacle: LocalizedStringKey? {
        guard let repo else { return nil }
        if repo.permissions?.push != true { return "You can't add builds to this repo. Pick one of your own." }
        if plan.isPrivate, !repo.isPrivate {
            return "This repo is public, so everyone could download your private app from it. Pick a private one."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.isSignedIn {
                    what
                    place
                    if let repo, obstacle == nil { cost(repo) }
                    start
                } else {
                    Section {
                        Button("Sign in to GitHub") { isSigningIn = true }
                    } footer: {
                        Text("The build runs with your GitHub account.")
                    }
                }
            }
            .navigationTitle("Build with Xcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $isSigningIn) { SignInView() }
            .onAppear {
                parity.xcodeBuilds.error = nil
                repoName = repoName ?? plan.repo
            }
            .task(id: "\(repoName ?? "") \(model.isSignedIn)") { await load() }
        }
    }

    private var what: some View {
        Section {
            LabeledContent("Project", value: plan.repo)
            if let target = plan.target { LabeledContent("App", value: target) }
            LabeledContent("Commit", value: String(plan.commit.prefix(7)))
            LabeledContent("Configuration", value: plan.configuration)
            Picker("Xcode", selection: $plan.xcode) {
                ForEach(versions, id: \.self) { Text(verbatim: $0).tag($0) }
            }
        } footer: {
            Text("The same as your last build here. Another Xcode version gives more differences.")
        }
    }

    private var place: some View {
        Section {
            NavigationLink {
                RepoChooser(recent: parity.places) { repoName = $0 }
            } label: {
                LabeledContent("Runs in", value: repoName ?? "")
            }
            if let error {
                ErrorRow(message: error) { await load() }
            } else if let obstacle {
                Label(obstacle, octicon: .alert).foregroundStyle(Primer.attention)
            } else if repo == nil {
                ProgressView()
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("The finished app is kept there as a release, and Parity finds it by itself.")
                if !hasWorkflow {
                    Text("xtool adds one file to its \(repo?.defaultBranch ?? "") branch: \(XcodeWorkflow.path)")
                }
                if isOtherRepo, plan.isPrivate, obstacle == nil {
                    Text("""
                    Your project is private, so this repo needs a secret named \(XcodeWorkflow.secret): a fine-grained \
                    token that can read the project's contents.
                    """)
                }
            }
        }
    }

    private func cost(_ repo: GitHubRepo) -> some View {
        Section {
            if repo.isPrivate {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("This uses paid Mac minutes").fontWeight(.semibold)
                        Text("""
                        In a private repo a Mac costs about $0.06 a minute, ten times a Linux one. A build often takes \
                        2 to 15 minutes, so up to about $1. GitHub Free includes $12 a month.
                        """)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(octicon: .alert).foregroundStyle(Primer.attention)
                }
            } else {
                Label("This repo is public, so GitHub's Macs are free.", octicon: .checkCircle)
            }
            if isOtherRepo, plan.isPrivate {
                Link(
                    "Add the secret on GitHub",
                    destination: URL(string: "https://github.com/\(repo.fullName)/settings/secrets/actions")!
                )
            }
        }
    }

    private var start: some View {
        Section {
            Button {
                Task { await begin() }
            } label: {
                HStack {
                    Text("Start the build").fontWeight(.semibold)
                    Spacer()
                    if parity.xcodeBuilds.isStarting { ProgressView() }
                }
            }
            .disabled(repo == nil || obstacle != nil || parity.xcodeBuilds.isStarting)
            if let error = parity.xcodeBuilds.error {
                Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
            }
            if let page = parity.xcodeBuilds.workflowPage {
                Button("Copy the workflow", octicon: .copy) { UIPasteboard.general.string = XcodeWorkflow.text }
                Link("Open GitHub to paste it", destination: page)
            }
        } footer: {
            if parity.xcodeBuilds.workflowPage != nil {
                Text("""
                xtool isn't allowed to add the file. Copy it, paste it on GitHub and commit, then start again. Or give \
                your GitHub app the Workflows permission (read and write).
                """)
            }
        }
    }

    private func load() async {
        guard model.isSignedIn, let repoName else { return }
        repo = nil
        error = nil
        do {
            let loaded = try await gitHub.repo(repoName)
            let file = try await gitHub.existingFile(loaded.fullName, path: XcodeWorkflow.path, ref: loaded.defaultBranch)
            guard !Task.isCancelled else { return }
            hasWorkflow = XcodeWorkflow.isCurrent(file?.decodedText)
            repo = loaded
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }

    private func begin() async {
        guard let repo else { return }
        do {
            let release = try await parity.xcodeBuilds.start(plan, in: repo)
            parity.remember(repo.fullName)
            if let release, let asset = release.assets.first(where: { $0.name == XcodeReference.asset }) {
                parity.choose(.release(repo: repo.fullName, tag: release.tagName, asset: asset), for: .xcode)
            } else {
                parity.followXcode()
            }
            dismiss()
        } catch {
            parity.xcodeBuilds.error = error.userMessage
        }
    }
}

/// How the build with Xcode is going
struct XcodeRunSection: View {
    @Environment(ParityController.self) private var parity

    private var builds: XcodeBuildController { parity.xcodeBuilds }

    var body: some View {
        if let run = builds.run {
            Section {
                PageLink(url: run.url) {
                    HStack(spacing: 12) {
                        OutcomeIcon(outcome: builds.outcome)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: run.plan.title)
                            Text(verbatim: builds.step ?? run.repo).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if builds.isRunning {
                            Text(run.startedAt, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                if builds.isRunning {
                    Button("Stop") { Task { await builds.stop() } }
                } else {
                    Button("Hide") { builds.clear() }
                }
                if let error = builds.error {
                    Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                }
            } header: {
                Text("Xcode build on GitHub")
            } footer: {
                if builds.isRunning {
                    Text("You can leave this page. Parity uses the build once it's done.")
                } else if builds.outcome == .failure {
                    Text("Tap it to read on GitHub what went wrong.")
                }
            }
        }
    }
}
