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
                        Label {
                            Text("""
                            Building on this iPhone is coming: the app needs SwiftBuild and the \
                            Swift/Clang compiler inside it first. Projects, GitHub and editing work now.
                            """)
                        } icon: {
                            Image(systemName: "hammer.circle")
                        }
                        .font(.footnote)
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
                                        .foregroundStyle(step.state == .waiting ? Color.secondary : Color.primary)
                                    if let detail = step.detail {
                                        Text(detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Button("Show log", action: showLog)
                    }
                }

                if let error = build.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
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
                    Button("Install an .ipa on another iPhone") { install.present() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if build.project != nil { actions }
        }
    }

    private var statusLine: String {
        if build.isRunning { return build.currentStepName ?? String(localized: "Starting…") }
        return build.succeeded == true ? String(localized: "Build succeeded") : String(localized: "Build failed")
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
                    build.start()
                } label: {
                    Label("Build & Run", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!build.canBuild)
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
            case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 22, height: 22)
    }
}

private struct ParityView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Parity checks come next", systemImage: "equal.circle")
        } description: {
            Text("""
            Here the app will compare each build with an Xcode build of the same project, file by \
            file: Info.plist keys, Assets.car, binaries and signatures. An Xcode reference can come \
            from a macOS GitHub Actions run.
            """)
        }
    }
}
