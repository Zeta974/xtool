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
    @State private var xcodeBuild: XcodeBuildPlan?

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

            if let plan = parity.plan { buildWithXcode(plan) }
            XcodeRunSection()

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
        .task(id: "\(build.project?.id ?? "") \(build.configuration.rawValue) \(build.isRunning) \(parity.xcodeBuilds.outcome)") {
            guard let project = build.project, !build.isRunning else { return }
            await parity.follow(project, configuration: build.configuration, among: store.projects)
        }
        .task(id: parity.xcodeBuilds.run) { await parity.xcodeBuilds.watch() }
        .sheet(item: $xcodeBuild) { XcodeBuildSheet(plan: $0) }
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

    private func buildWithXcode(_ plan: XcodeBuildPlan) -> some View {
        Section {
            Button("Build this commit with Xcode", octicon: .markGithub) { xcodeBuild = plan }
                .disabled(!plan.isPossible || parity.xcodeBuilds.isRunning)
        } footer: {
            if plan.isPossible {
                Text("On a Mac of GitHub's. Mac minutes cost money in private repos: you see how much before it starts.")
            } else {
                Text("Xcode can't build an app from a Package.swift, so there's nothing to compare this one with.")
            }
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

extension XcodeBuildPlan: Identifiable {
    var id: String { tag }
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
