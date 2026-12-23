import SwiftUI

struct BuildView: View {
    enum Pane: Hashable { case build, debug, parity }

    @Environment(InstallController.self) private var install
    @State private var section: Pane = .build

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .build: BuildRunView(showLog: { section = .debug })
                case .debug: DebugView()
                case .parity: ParityView()
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Install an app", systemImage: "square.and.arrow.down.on.square") {
                        install.present()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("View", selection: $section) {
                        Text("Build").tag(Pane.build)
                        Text("Debug").tag(Pane.debug)
                        Text("Parity").tag(Pane.parity)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                // The picker has its own glass: without this, iOS draws a second one around it.
                .sharedBackgroundVisibility(.hidden)
            }
        }
    }

    private var title: LocalizedStringKey {
        switch section {
        case .build: "Build"
        case .debug: "Debug"
        case .parity: "Parity"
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
                        ProjectBadge(name: project.name, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(project.name).font(.headline)
                            Text(project.branch).font(.footnote).foregroundStyle(.secondary)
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
                            systemImage: "hammer.circle"
                        )
                        .font(.footnote)
                    }
                } else if sdk.installed == nil {
                    Section {
                        NavigationLink {
                            SDKView()
                        } label: {
                            Label("Get the iOS SDK", systemImage: "square.and.arrow.down")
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
                                .tint(build.succeeded == false ? .red : .accentColor)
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
                        Button("Install again", systemImage: "square.and.arrow.down.on.square") { installApp(app) }
                    }
                }

                if let error = build.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .overlay {
            if build.project == nil {
                ContentUnavailableView {
                    Label("Pick a project", systemImage: "hammer")
                } description: {
                    Text("Open a project and tap Build, or choose one here.")
                } actions: {
                    projectMenu.buttonStyle(.borderedProminent)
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
        if let account = account.account, account.team != nil, devices.selected != nil {
            install.start(account: account, devices: devices)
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
                    Label("Build & Run", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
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
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
        .frame(width: 22, height: 22)
    }
}
