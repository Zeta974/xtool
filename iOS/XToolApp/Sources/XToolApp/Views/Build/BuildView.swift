import SwiftUI

struct BuildView: View {
    enum Pane: Hashable { case build, debug, parity }

    @State private var section: Pane = .build

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .build: BuildRunView(showLog: { section = .debug })
                case .debug: LogView()
                case .parity: ParityView()
                }
            }
            .navigationTitle(title)
            .toolbar {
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
    var showLog: () -> Void

    var body: some View {
        @Bindable var build = build
        List {
            Section {
                projectPicker
                if build.project != nil {
                    Picker("Workflow", selection: $build.workflowID) {
                        if build.workflows.isEmpty { Text("None").tag(Int?.none) }
                        ForEach(build.workflows) { Text($0.name).tag(Int?.some($0.id)) }
                    }
                    .onChange(of: build.workflowID) { _, id in
                        guard let project = build.project else { return }
                        store.update(project.id) { $0.buildWorkflowID = id }
                        Task { await build.loadLatestRun() }
                    }
                    if let project = build.project {
                        LabeledContent("Branch", value: project.branch)
                    }
                }
            } footer: {
                Text("""
                v1 builds on GitHub Actions: pick a workflow with a workflow_dispatch trigger, \
                such as one that runs xtool or xcodebuild. Building on this iPhone or on your \
                Android or Mac builder comes later.
                """)
            }

            if let run = build.run {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(run.displayTitle ?? run.name ?? "Run").font(.headline).lineLimit(1)
                            Spacer()
                            StatusChip(text: run.outcome.title, color: run.outcome.color)
                        }
                        ProgressView(value: build.progress)
                            .tint(run.outcome == .failure ? .red : .accentColor)
                        HStack {
                            Text(build.currentStepName ?? "#\(run.runNumber) · \(run.headSha.prefix(7))")
                                .lineLimit(1)
                            Spacer()
                            Text(build.progress, format: .percent.precision(.fractionLength(0)))
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                ForEach(build.jobs) { job in
                    SwiftUI.Section {
                        ForEach(job.steps ?? []) { step in
                            HStack(spacing: 12) {
                                OutcomeIcon(outcome: step.outcome)
                                Text(step.name)
                                    .fontWeight(step.outcome == .running ? .semibold : .regular)
                                    .foregroundStyle(Self.isWaiting(step) ? Color.secondary : Color.primary)
                                    .lineLimit(2)
                                Spacer()
                                if let duration = duration(step.startedAt, step.completedAt) {
                                    Text(duration).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text(job.name)
                            Spacer()
                            Button("Log") {
                                Task { await build.loadLog(for: job) }
                                showLog()
                            }
                            .font(.footnote)
                        }
                    }
                }

                if !build.artifacts.isEmpty {
                    SwiftUI.Section("Artifacts") {
                        ForEach(build.artifacts) { artifact in
                            Link(destination: run.htmlURL) {
                                LabeledContent {
                                    Text(artifact.expired ? String(localized: "Expired") : artifact.sizeInBytes.byteCount)
                                } label: {
                                    Label(artifact.name, systemImage: "shippingbox")
                                }
                            }
                        }
                    }
                }
            }

            if let error = build.error {
                SwiftUI.Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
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
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if build.project != nil { actions }
        }
        .refreshable { await build.refreshRun() }
    }

    @ViewBuilder
    private var projectPicker: some View {
        if let project = build.project {
            HStack(spacing: 12) {
                ProjectBadge(name: project.name, size: 32)
                Text(project.name).font(.headline)
                Spacer()
                projectMenu
            }
        }
    }

    private var projectMenu: some View {
        Menu(build.project == nil ? "Choose project" : "Change") {
            ForEach(store.projects) { project in
                Button(project.fullName) { build.select(project) }
            }
        }
        .disabled(store.projects.isEmpty)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if build.isRunning {
                Button(role: .destructive) {
                    Task { await build.stop() }
                } label: {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    Task { await build.start() }
                } label: {
                    HStack {
                        if build.isStarting { ProgressView() } else { Image(systemName: "play.fill") }
                        Text("Build")
                    }
                    .frame(maxWidth: .infinity)
                    .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(build.workflowID == nil || build.isStarting)
                if build.run != nil {
                    Button {
                        Task { await build.rerun() }
                    } label: {
                        Text("Run again").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private static func isWaiting(_ step: GitHubJob.Step) -> Bool {
        step.outcome == .queued || step.outcome == .skipped
    }

    private func duration(_ start: Date?, _ end: Date?) -> String? {
        guard let start else { return nil }
        let seconds = Int((end ?? .now).timeIntervalSince(start))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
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
