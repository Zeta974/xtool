import SwiftUI

/// Settings › Update: builds xtool's newest version on this iPhone and installs it over this one.
struct UpdateView: View {
    @Environment(AppModel.self) private var model
    @Environment(UpdateController.self) private var update
    @Environment(BuildController.self) private var build
    @Environment(InstallController.self) private var install
    @Environment(AccountController.self) private var account
    @Environment(DeviceController.self) private var devices
    @Environment(SDKController.self) private var sdk
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            versions
            if update.isShown(in: build) { progress }
            if let error { Section { Label(verbatim: error, octicon: .alert).textSelection(.enabled) } }
            if build.canBuild {
                if !missing.isEmpty { requirements }
                actions
            } else {
                Section {
                    Label("This version of the app comes without the compilers, so it can't build.", octicon: .tools)
                        .font(.footnote)
                }
            }
            if !update.news.isEmpty {
                Section("What's new") {
                    ForEach(update.news) { commit in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: commit.title)
                            Text(verbatim: commit.when).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Update")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if update.isLoading {
                ProgressView()
            } else {
                Button("Look again", octicon: .sync) { Task { await update.load(devices: devices) } }.disabled(isBusy)
            }
        }
        .task {
            if !isBusy { await update.load(devices: devices) }
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active, !isBusy else { return }
            Task { await update.load(devices: devices) }
        }
    }

    // MARK: - Versions

    private var versions: some View {
        Section {
            LabeledContent("This version") {
                Text(verbatim: update.installedCommit.map { String($0.prefix(7)) } ?? String(localized: "Unknown"))
            }
            LabeledContent("Newest version") {
                if let newest = update.commits.first {
                    Text(verbatim: "\(newest.sha.prefix(7)), \(newest.when)")
                } else if update.isLoading {
                    ProgressView()
                }
            }
            if let project = update.project {
                Picker("Branch", selection: Binding { project.branch } set: { branch in
                    Task { await update.use(branch: branch) }
                }) {
                    ForEach(update.branches, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                .disabled(isBusy || update.isLoading)
                if sdk.installed.count > 1 {
                    Picker("SDK", selection: Binding { sdk.sdk(for: project)?.id } set: { update.use(sdk: $0) }) {
                        ForEach(sdk.installed) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                    }
                    .disabled(isBusy)
                }
            }
        } footer: {
            if update.isUpToDate {
                Text("You have the newest version.")
            } else if update.installedCommit == nil {
                Text("Only versions that xtool built itself know which one they are.")
            }
        }
    }

    // MARK: - What's needed

    private enum Need: Hashable { case sdk, device, account }

    private var missing: [Need] {
        var needs: [Need] = []
        if sdk.installed.isEmpty { needs.append(.sdk) }
        if devices.thisDevice == nil { needs.append(.device) }
        if account.signer?.isReady != true { needs.append(.account) }
        return needs
    }

    private var requirements: some View {
        Section("Needed first") {
            ForEach(missing, id: \.self) { need in
                switch need {
                case .sdk: NavigationLink("Get the iOS SDK") { SDKView() }
                case .device: NavigationLink("Pair this iPhone") { DevicesView() }
                case .account: NavigationLink("Sign in with your Apple ID") { AppleAccountView() }
                }
            }
        }
    }

    // MARK: - Updating

    private var actions: some View {
        Section {
            if isBusy, update.isShown(in: build) {
                Button("Stop") {
                    if build.isRunning { build.stop() } else { install.stop() }
                }
                .disabled(update.isPacking)
            } else {
                Button(update.isUpToDate ? "Build and install again" : "Update xtool") {
                    update.start(.install, model: model)
                }
                .disabled(isBusy || update.project == nil || !missing.isEmpty)
                Button("Build an .ipa") { update.start(.ipa, model: model) }
                    .disabled(isBusy || update.project == nil || missing.contains(.sdk))
            }
            if let ipa = update.ipa {
                ShareLink(item: ipa) { Label("Save or share xtool.ipa", octicon: .share) }
            }
        } footer: {
            Text("""
            xtool gets its newest code from GitHub, builds it on this iPhone and installs it over itself. Your \
            projects and accounts stay. At the end xtool goes to the Home Screen: open it again after the message. The first \
            time takes longest and downloads several hundred MB. The .ipa isn't signed: the tool that installs it \
            does that.
            """)
        }
        .foregroundStyle(Color.primary)
    }

    private var progress: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Text(status).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.vertical, 4)
            Button("Show the build") { model.tab = .build }
        }
        .tint(Color.primary)
        .foregroundStyle(Color.primary)
    }

    private var isBusy: Bool { build.isRunning || install.isWorking || update.isPacking }

    /// How installing the update goes; nil while something else is installed.
    private var installPhase: InstallController.Phase? {
        guard update.goal == .install, let app = build.app, install.source == .file(app) else { return nil }
        return install.phase
    }

    private var fraction: Double? {
        if update.isPacking { return nil }
        if case .working(_, let progress) = installPhase { return progress.map { min(max($0, 0), 1) } }
        return build.progress
    }

    private var status: String {
        if update.isPacking { return String(localized: "Packing the .ipa") }
        if build.isRunning { return build.status }
        switch installPhase {
        case .working(let stage, _): return stage
        // Otherwise iOS would have ended this app.
        case .installed: return String(localized: """
        Installed as another app next to this one, because this one was signed by another team.
        """)
        case .failed: return String(localized: "Not installed")
        case .ready, nil: break
        }
        return build.succeeded == true ? String(localized: "Build succeeded") : String(localized: "Build failed")
    }

    private var error: String? {
        if let error = update.error { return error }
        guard update.isShown(in: build) else { return nil }
        if case .failed(let message) = installPhase { return message }
        return build.error
    }
}

private extension GitHubCommitSummary {
    var title: String { String(commit.message.prefix { !$0.isNewline }) }
    var when: String { commit.author?.date?.relative ?? "" }
}
