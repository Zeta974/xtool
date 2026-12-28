import SwiftUI

struct BuildView: View {
    enum Pane: Hashable { case build, log, parity }

    @Environment(InstallController.self) private var install
    @Environment(ParityController.self) private var parity
    @Environment(BuildController.self) private var build
    @State private var pane: Pane = .build
    /// What's searched for, for each pane
    @State private var queries: [Pane: String] = [:]

    private var query: Binding<String> {
        Binding { [pane] in queries[pane] ?? "" } set: { [pane] in queries[pane] = $0 }
    }

    /// While an app is built, or installed right after that
    private var isBusy: Bool {
        build.isRunning || (install.isWorking && build.app.map { install.source == .file($0) } == true)
    }

    /// What the search field says, or nil if there's nothing to search.
    private var searchPrompt: LocalizedStringKey? {
        switch pane {
        case .build: nil
        case .log: "Find in log"
        case .parity: parity.report == nil ? nil : "Find a difference"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch pane {
                case .build: BuildRunView(showLog: { pane = .log })
                case .log: LogView(query: query.wrappedValue)
                case .parity: ParityView(query: query.wrappedValue)
                }
            }
            .safeAreaBar(edge: .top) {
                VStack(spacing: 6) {
                    if let searchPrompt {
                        SearchField(prompt: searchPrompt, text: query).padding(.horizontal)
                    }
                    ChipBar {
                        ChipPicker(selection: $pane, options: [
                            ChipOption(.build, String(localized: "Build"), .tools),
                            ChipOption(.log, String(localized: "Build log"), .log),
                            ChipOption(.parity, String(localized: "Parity"), .gitCompare),
                        ])
                    }
                }
            }
            .navigationTitle("Build")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if isBusy {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Stop", octicon: .stop) {
                            if build.isRunning { build.stop() } else { install.stop() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Primer.dangerEmphasis)
                    }
                    // Keeps the red off the button next to it.
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Install an app", octicon: .download) { install.present() }
                }
            }
        }
    }
}

private struct BuildRunView: View {
    @Environment(BuildController.self) private var build
    @Environment(ProjectStore.self) private var store
    @Environment(InstallController.self) private var install
    @Environment(AccountController.self) private var account
    @Environment(DeviceController.self) private var devices
    @Environment(SDKController.self) private var sdk
    @Environment(AppModel.self) private var model
    var showLog: () -> Void

    var body: some View {
        @Bindable var build = build
        List {
            if let project = build.project {
                Section {
                    HStack(spacing: 12) {
                        Avatar(owner: project.owner, size: 38, isRound: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(project.name).font(.headline)
                            HStack(spacing: 4) {
                                Image(octicon: .gitBranch, size: 13)
                                Text(project.branch).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        projectMenu
                    }
                    if build.projectFiles.count > 1, build.choices.isEmpty { projectFilePicker(for: project) }
                    if build.targets.count > 1, build.targetChoices.isEmpty { targetPicker(for: project) }
                    Picker("Configuration", selection: $build.configuration) {
                        ForEach(BuildRequest.Configuration.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if sdk.installed.count > 1 { sdkPicker(for: project) }
                    if !devices.paired.isEmpty { devicePicker }
                    if account.accounts.count + account.certificates.count > 1 {
                        AccountPicker(title: "Sign with").disabled(isInstalling)
                    }
                }

                if !build.canBuild {
                    Section {
                        Label(
                            "This version of the app comes without the compilers, so it can't build.",
                            octicon: .tools
                        )
                        .font(.footnote)
                    }
                } else if let activity = sdk.activity {
                    Section { SDKProgress(activity: activity) }
                } else if sdk.installed.isEmpty {
                    Section {
                        NavigationLink {
                            SDKView()
                        } label: {
                            Label { Text("Get the iOS SDK") } icon: { XcodeIcon() }
                        }
                        if let error = sdk.error {
                            Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                        }
                    } footer: {
                        Text("Building needs Apple's iOS SDK, which comes with Xcode.")
                    }
                }

                if !build.choices.isEmpty {
                    Section("What do you want to build?") {
                        ForEach(build.choices, id: \.self) { file in
                            Button(file) { pick(file, for: project) }
                        }
                    }
                }

                if !build.targetChoices.isEmpty {
                    Section("Which app do you want to build?") {
                        ForEach(build.targetChoices) { target in
                            Button {
                                choose(target: target.name, for: project)
                                start()
                            } label: {
                                AppTargetRow(target: target)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if build.isRunning || build.succeeded != nil {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            progressBar.tint(hasFailed ? Primer.danger : Primer.success)
                            HStack(alignment: .firstTextBaseline) {
                                Text(statusLine).lineLimit(2)
                                Spacer(minLength: 8)
                                StepTimeText(time: isInstalling ? install.time : build.time)
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !build.steps.isEmpty {
                    Section("Steps") {
                        ForEach(steps) { step in
                            HStack(spacing: 12) {
                                StepIcon(state: step.state)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title)
                                        .fontWeight(step.state == .running ? .semibold : .regular)
                                    if let detail = step.detail {
                                        Text(detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                StepTimeText(time: step.time)
                                    .font(.subheadline)
                                    .foregroundStyle(step.state == .running ? Primer.attention : Primer.muted)
                            }
                        }
                    }
                }

                if let app = build.app, !isBusy { installSection(app) }

                if let error = build.error ?? installError {
                    Section {
                        Label(verbatim: error, octicon: .alert)
                            .foregroundStyle(Primer.attention)
                            .textSelection(.enabled)
                    }
                }

                if build.isRunning || !build.log.isEmpty {
                    Section {
                        LogBox(entries: build.log)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(LogBox.background)
                    } header: {
                        HStack {
                            Text("Log")
                            Spacer()
                            Button("Show all", action: showLog).font(.subheadline)
                        }
                    }
                }
            }
        }
        // Also after a build, which gets the newest code.
        .task(id: [build.project?.id, build.project?.projectFile, build.isRunning ? "running" : nil]) {
            await build.findProjectFiles()
        }
        .overlay {
            if build.project == nil {
                ContentUnavailableView {
                    Label("Pick a project", octicon: .tools, size: 44)
                } description: {
                    Text("Open a project and tap Build, or choose one here.")
                } actions: {
                    projectMenu.primaryButton()
                    Button("Install an .ipa") { install.present() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if build.project != nil, !isBusy { actions }
        }
    }

    // MARK: - Installing what was built

    /// How installing the last build goes; nil while the install sheet has another app.
    private var installPhase: InstallController.Phase? {
        guard let app = build.app, install.source == .file(app) else { return nil }
        return install.phase
    }

    private var isInstalling: Bool {
        if case .working = installPhase { true } else { false }
    }

    private var isBusy: Bool { build.isRunning || isInstalling }

    private var installError: String? {
        if case .failed(let message) = installPhase { message } else { nil }
    }

    private var hasFailed: Bool { build.succeeded == false || installError != nil }

    private var steps: [BuildStep] {
        let title = String(localized: "Sign and install")
        let step: BuildStep? = switch installPhase {
        case .working:
            BuildStep(
                id: "install", title: title, state: .running, detail: install.hint ?? install.stage, time: install.time
            )
        case .installed: BuildStep(id: "install", title: title, state: .done, time: install.time)
        case .failed: BuildStep(id: "install", title: title, state: .failed, time: install.time)
        case .ready, nil: nil
        }
        return build.steps + [step].compactMap { $0 }
    }

    @ViewBuilder
    private var progressBar: some View {
        if case .working(_, let progress) = installPhase {
            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        } else {
            ProgressView(value: build.progress)
        }
    }

    private var devicePicker: some View {
        @Bindable var devices = devices
        return Picker("Install on", selection: $devices.selectedUDID) {
            ForEach(devices.paired) { device in
                Text(devices.name(of: device.udid)).tag(Optional(device.udid))
            }
        }
        .disabled(isInstalling)
    }

    private func installSection(_ app: URL) -> some View {
        Section {
            if devices.selected == nil {
                NavigationLink("Add a device") { DevicesView() }
            }
            if account.signer?.isReady != true {
                NavigationLink("Sign in with your Apple ID") { AppleAccountView() }
            }
            if case .installed(let bundleID) = installPhase {
                Button("Open with the debugger", octicon: .bug) { model.run(app, bundleID: bundleID) }
            }
            if canInstall {
                Button(installPhase == .ready ? "Install" : "Install again", octicon: .download) { installApp(app) }
            }
            if case .installed = installPhase {
                if !install.leftOut.isEmpty {
                    Label(
                        "Signed without these, which the profiles don't have: \(install.leftOut.joined(separator: ", "))",
                        octicon: .alert
                    )
                    .font(.footnote)
                }
                if let warning = install.warning {
                    Label(verbatim: warning, octicon: .alert).font(.footnote)
                }
            }
        } footer: {
            if !canInstall {
                Text("The app is built. This is still needed to install it.")
            } else if case .installed = installPhase {
                Text("""
                If it doesn't open, trust the developer in Settings › General › VPN & Device Management, and turn \
                on Developer Mode in Settings › Privacy & Security.
                """)
            }
        }
    }

    private var canInstall: Bool { account.signer?.isReady == true && devices.selected != nil }

    private var statusLine: String {
        switch installPhase {
        case .working(let stage, _): return stage
        case .installed: return String(localized: "Installed")
        case .failed: return String(localized: "Not installed")
        case .ready, nil: break
        }
        if build.isRunning { return build.status }
        return build.succeeded == true ? String(localized: "Build succeeded") : String(localized: "Build failed")
    }

    /// Remembers which of the repo's projects to build, and builds it.
    private func pick(_ file: String, for project: Project) {
        choose(file, for: project)
        start()
    }

    private func choose(_ file: String?, for project: Project) {
        var project = project
        project.projectFile = file
        project.target = nil
        store.update(project.id) { [project] in
            $0.projectFile = project.projectFile
            $0.target = nil
        }
        build.select(project)
    }

    private func choose(target: String?, for project: Project) {
        store.update(project.id) { $0.target = target }
        var project = project
        project.target = target
        build.select(project)
    }

    private func sdkPicker(for project: Project) -> some View {
        let selection = Binding { sdk.sdk(for: project)?.id } set: { id in
            store.update(project.id) { $0.sdk = id }
            var project = project
            project.sdk = id
            build.select(project)
        }
        return Picker("SDK", selection: selection) {
            ForEach(sdk.installed) { Text(verbatim: $0.name).tag(Optional($0.id)) }
        }
        .disabled(isBusy)
    }

    private func targetPicker(for project: Project) -> some View {
        let target = Binding { project.target } set: { choose(target: $0, for: project) }
        return Menu {
            Picker("App", selection: target) {
                ForEach(build.targets) { app in
                    Label {
                        Text(verbatim: app.name)
                        if let bundleID = app.bundleID { Text(verbatim: bundleID) }
                    } icon: {
                        if let icon = AppTargetRow.picture(app.icon) { Image(uiImage: icon) }
                    }
                    .tag(Optional(app.name))
                }
            }
        } label: {
            HStack {
                if let app = build.targets.first(where: { $0.name == project.target }) {
                    AppTargetRow(target: app)
                } else {
                    LabeledContent("App", value: String(localized: "Choose"))
                }
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    private func projectFilePicker(for project: Project) -> some View {
        let file = Binding { project.projectFile } set: { choose($0, for: project) }
        return Picker("What to build", selection: file) {
            // It may be gone from the repo, or not picked yet.
            if project.projectFile.map({ !build.projectFiles.contains($0) }) ?? true {
                Text("Choose").tag(project.projectFile)
            }
            ForEach(build.projectFiles, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
        }
        .disabled(isBusy)
    }

    private func start() {
        guard let sdk = sdk.sdk(for: build.project) else { return }
        // Building goes on in the background, but iOS then gives it less.
        UIApplication.shared.isIdleTimerDisabled = true
        build.start(
            sdk: sdk, installs: canInstall,
            onBuilt: { app in
                installApp(app)
                return install.isWorking
            },
            onEnd: { UIApplication.shared.isIdleTimerDisabled = false }
        )
    }

    private func installApp(_ app: URL) {
        guard !install.isWorking else { return }
        install.prepare(built: app)
        if canInstall, let signer = account.signer { install.start(signer: signer, devices: devices, after: build) }
    }

    private var projectMenu: some View {
        Menu(build.project == nil ? "Choose project" : "Change") {
            ForEach(store.projects) { project in
                Button(project.fullName) { build.select(project) }
            }
        }
        .disabled(store.projects.isEmpty || isBusy)
    }

    private var actions: some View {
        Button {
            start()
        } label: {
            Label("Build & Run", octicon: .play)
                .frame(maxWidth: .infinity)
                .fontWeight(.semibold)
        }
        .primaryButton()
        .disabled(!build.canBuild || sdk.installed.isEmpty || sdk.activity != nil)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

private struct StepIcon: View {
    var state: BuildStep.State

    var body: some View {
        Group {
            switch state {
            case .running: ProgressView().controlSize(.small)
            case .done: Image(octicon: .checkCircleFill).foregroundStyle(Primer.success)
            case .failed: Image(octicon: .xCircleFill).foregroundStyle(Primer.danger)
            }
        }
        .frame(width: 22, height: 22)
    }
}
