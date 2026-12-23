import SwiftUI

struct BuildView: View {
    enum Pane: Hashable { case build, console, log, crashes, parity }

    @Environment(InstallController.self) private var install
    @State private var pane: Pane = .build

    var body: some View {
        NavigationStack {
            Group {
                switch pane {
                case .build: BuildRunView(showLog: { pane = .log })
                case .console: ConsoleView()
                case .log: LogView()
                case .crashes: CrashLogsView()
                case .parity: ParityView()
                }
            }
            .safeAreaBar(edge: .top) {
                ChipBar {
                    ChipPicker(selection: $pane, options: [
                        ChipOption(.build, String(localized: "Build"), .tools),
                        ChipOption(.console, String(localized: "Console"), .terminal),
                        ChipOption(.log, String(localized: "Build log"), .log),
                        ChipOption(.crashes, String(localized: "Crash logs"), .alert),
                        ChipOption(.parity, String(localized: "Parity"), .gitCompare),
                    ])
                }
            }
            .navigationTitle("Build")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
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
                    Picker("Configuration", selection: $build.configuration) {
                        ForEach(BuildRequest.Configuration.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    LabeledContent("Runs on", value: String(localized: "This iPhone"))
                }

                if !build.canBuild {
                    Section {
                        Label(
                            "This version of the app comes without the compilers, so it can't build.",
                            octicon: .tools
                        )
                        .font(.footnote)
                    }
                } else if sdk.installed == nil {
                    Section {
                        NavigationLink {
                            SDKView()
                        } label: {
                            Label { Text("Get the iOS SDK") } icon: { XcodeIcon() }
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

                if build.isRunning || build.succeeded != nil {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: build.progress)
                                .tint(build.succeeded == false ? Primer.danger : Primer.success)
                            Text(statusLine)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !build.steps.isEmpty {
                    Section("Steps") {
                        ForEach(build.steps) { step in
                            HStack(spacing: 12) {
                                StepIcon(state: step.state)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title)
                                        .fontWeight(step.state == .running ? .semibold : .regular)
                                    if let detail = step.detail {
                                        Text(detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Button("Show log", action: showLog)
                    }
                }

                if let app = build.app, !build.isRunning {
                    Section {
                        Button("Install again", octicon: .download) { installApp(app) }
                    }
                }

                if let error = build.error {
                    Section {
                        Label(verbatim: error, octicon: .alert)
                            .foregroundStyle(Primer.attention)
                            .textSelection(.enabled)
                    }
                }
            }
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
            if build.project != nil { actions }
        }
    }

    private var statusLine: String {
        if build.isRunning { return build.activity ?? build.currentStepName ?? String(localized: "Starting…") }
        return build.succeeded == true ? String(localized: "Build succeeded") : String(localized: "Build failed")
    }

    /// Remembers which of the repo's projects to build, and builds it.
    private func pick(_ file: String, for project: Project) {
        store.update(project.id) { $0.projectFile = file }
        var project = project
        project.projectFile = file
        build.select(project)
        start()
    }

    private func start() {
        // Building stops while the app is in the background, so the screen stays on.
        UIApplication.shared.isIdleTimerDisabled = true
        build.start(onBuilt: installApp, onEnd: { UIApplication.shared.isIdleTimerDisabled = false })
    }

    private func installApp(_ app: URL) {
        install.present(.file(app))
        if let signer = account.signer, signer.isReady, devices.selected != nil {
            install.start(signer: signer, devices: devices)
        }
    }

    private var projectMenu: some View {
        Menu(build.project == nil ? "Choose project" : "Change") {
            ForEach(store.projects) { project in
                Button(project.fullName) { build.select(project) }
            }
        }
        .disabled(store.projects.isEmpty || build.isRunning)
    }

    private var actions: some View {
        Group {
            if build.isRunning {
                Button(role: .destructive) {
                    build.stop()
                } label: {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    start()
                } label: {
                    Label("Build & Run", octicon: .play)
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .primaryButton()
                .disabled(!build.canBuild || sdk.installed == nil)
            }
        }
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
