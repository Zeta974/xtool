import Dependencies
import SwiftUI
import UniformTypeIdentifiers

/// The Parity pane: compares a build with Xcode's build of the same project, file by file.
struct ParityView: View {
    var query: String
    @Environment(ParityController.self) private var parity
    @Environment(BuildController.self) private var build
    @Environment(ProjectStore.self) private var store
    @State private var pickingFileFor: ParityController.Side?
    @State private var pickingReleaseFor: ParityController.Side?

    var body: some View {
        List {
            Section {
                row(.xcode, title: "Xcode build") { XcodeIcon() }
                row(.xtool, title: "xtool build") { IconTile(octicon: .terminal, color: Primer.neutralEmphasis) }
            } footer: {
                if parity.hasOtherCode {
                    Text("Xcode's build is from another commit, so changes in the code show up as differences too.")
                } else {
                    Text("Your last build and Xcode's are chosen for you. Others can be an .ipa, or a .zip of the .app.")
                }
            }

            Section {
                if let status = parity.status {
                    HStack {
                        ProgressView()
                        Text(status).foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop") { parity.stop() }
                    }
                } else {
                    Button("Compare") { parity.compare() }
                        .fontWeight(.semibold)
                        .disabled(!parity.canCompare)
                }
            }

            if let error = parity.error {
                Section {
                    Label(verbatim: error, octicon: .alert).foregroundStyle(Primer.attention)
                }
            }
            if let report = parity.report {
                ReportSections(report: report, query: query)
            }
        }
        .task(id: "\(build.project?.id ?? "") \(build.configuration.rawValue) \(build.isRunning)") {
            guard let project = build.project, !build.isRunning else { return }
            await parity.follow(project, configuration: build.configuration, among: store.projects)
        }
        .fileImporter(isPresented: filePickerBinding, allowedContentTypes: Self.types) { result in
            guard let side = lastFileSide else { return }
            switch result {
            case .success(let url): parity.chooseFile(url, for: side)
            case .failure(let error): parity.error = error.userMessage
            }
        }
        .sheet(item: $pickingReleaseFor) { side in
            ReleasePicker { parity.choose($0, for: side) }
        }
    }

    /// The importer clears its binding before it reports the file, so the side is kept apart.
    @State private var lastFileSide: ParityController.Side?

    private var filePickerBinding: Binding<Bool> {
        Binding { pickingFileFor != nil } set: { if !$0 { pickingFileFor = nil } }
    }

    private static let types: [UTType] = [
        .zip, UTType("com.apple.itunes.ipa"), UTType(filenameExtension: "ipa"),
    ].compactMap { $0 }

    private func row(
        _ side: ParityController.Side, title: LocalizedStringKey, @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let input = parity.inputs[side] {
                        Text(input.title).font(.caption).foregroundStyle(.secondary)
                        if let subtitle = input.subtitle {
                            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } icon: {
                icon()
            }
            Spacer()
            Menu(parity.inputs[side] == nil ? "Choose" : "Change") {
                if side == .xtool, let built = parity.built {
                    Button("The last build", octicon: .tools) { parity.choose(built, for: side) }
                }
                Button("From Files", octicon: .fileDirectory) {
                    lastFileSide = side
                    pickingFileFor = side
                }
                Button("From a GitHub release", octicon: .package) { pickingReleaseFor = side }
            }
            .disabled(parity.isWorking)
        }
    }
}

extension ParityController.Side: Identifiable {
    var id: Self { self }
}

private struct ReportSections: View {
    var report: ParityReport
    var query: String

    /// The groups with differences, only with the ones searched for.
    private var shown: [ParityReport.Group] {
        report.groups.compactMap { group in
            let differences = group.differences.filter {
                query.isEmpty || $0.subject.localizedCaseInsensitiveContains(query)
                    || $0.detail.localizedCaseInsensitiveContains(query)
            }
            return differences.isEmpty ? nil : ParityReport.Group(name: group.name, differences: differences)
        }
    }

    private var share: Double {
        report.totalFiles == 0 ? 1 : Double(report.matchingFiles) / Double(report.totalFiles)
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    // Rounded down, so that 100% means every file.
                    Text((share * 100).rounded(.down) / 100, format: .percent.precision(.fractionLength(0)))
                        .font(.largeTitle.bold())
                    Spacer()
                    StatusChip(
                        text: report.isIdentical ? "1:1" : "\(report.differenceCount) differences",
                        color: report.isIdentical ? Primer.success : Primer.attention
                    )
                }
                ProgressView(value: share).tint(report.isIdentical ? Primer.success : Primer.attention)
                Text("\(report.matchingFiles) of \(report.totalFiles) files match in \(report.appName)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            ShareLink("Share report", item: report.text)
        }

        ForEach(shown) { group in
            Section {
                ForEach(group.differences) { difference in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(difference.subject).font(.footnote.monospaced().weight(.semibold))
                        Text(difference.detail).font(.caption).foregroundStyle(.secondary).lineLimit(6)
                    }
                    .textSelection(.enabled)
                }
            } header: {
                Text("\(group.name) (\(group.differences.count))")
            }
        }

        Section("No differences in") {
            ForEach(report.groups.filter(\.differences.isEmpty)) { group in
                Label {
                    Text(group.name)
                } icon: {
                    Image(octicon: .checkCircleFill).foregroundStyle(Primer.success)
                }
            }
            ForEach(report.notes, id: \.self) { note in
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// Picks an app archive from the releases of one of the projects.
private struct ReleasePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectStore.self) private var store
    @Dependency(\.gitHub) private var gitHub
    var choose: (ParityController.Input) -> Void

    @State private var repo: String?
    @State private var releases: [GitHubRelease] = []
    @State private var error: String?
    @State private var isLoading = false

    private static func isApp(_ asset: GitHubRelease.Asset) -> Bool {
        let name = asset.name.lowercased()
        return name.hasSuffix(".ipa") || (name.hasSuffix(".zip") && name.contains("app"))
    }

    private var releasesWithApps: [GitHubRelease] {
        releases.filter { $0.assets.contains(where: Self.isApp) }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Project", selection: $repo) {
                    ForEach(store.projects) { Text($0.fullName).tag(Optional($0.fullName)) }
                }
                if let error { ErrorRow(message: error) { await load() } }
                ForEach(releasesWithApps) { release in
                    Section(release.tagName) {
                        ForEach(release.assets.filter(Self.isApp)) { asset in
                            Button {
                                choose(.release(repo: repo ?? "", tag: release.tagName, asset: asset))
                                dismiss()
                            } label: {
                                LabeledContent(asset.name, value: asset.size.byteCount)
                            }
                            .tint(.primary)
                        }
                    }
                }
            }
            .overlay {
                if store.projects.isEmpty {
                    EmptyState("Add a project first", octicon: .fileDirectory)
                } else if isLoading {
                    ProgressView()
                } else if releasesWithApps.isEmpty, error == nil {
                    EmptyState("No apps in its releases", octicon: .package)
                }
            }
            .navigationTitle("GitHub release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { repo = repo ?? store.projects.first?.fullName }
            .task(id: repo) { await load() }
        }
    }

    private func load() async {
        guard let repo else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            releases = try await gitHub.releases(repo)
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            releases = []
            self.error = error.userMessage
        }
    }
}
