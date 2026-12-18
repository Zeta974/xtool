import SwiftUI

/// The log of one Actions job, with filters. The on-device console lands here later.
struct LogView: View {
    @Environment(BuildController.self) private var build
    @State private var filter: Filter = .all
    @State private var query = ""

    enum Filter: Hashable { case all, errors, warnings }

    private var lines: [(offset: Int, element: Substring)] {
        Array(build.log.split(separator: "\n", omittingEmptySubsequences: false).enumerated()).filter { _, line in
            let lower = line.lowercased()
            let kept = switch filter {
            case .all: true
            case .errors: lower.contains("error")
            case .warnings: lower.contains("warning")
            }
            return kept && (query.isEmpty || line.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter) {
                    Text("All").tag(Filter.all)
                    Text("Errors").tag(Filter.errors)
                    Text("Warnings").tag(Filter.warnings)
                }
                .pickerStyle(.segmented)
                jobMenu
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines, id: \.offset) { _, line in
                        Text(Self.clean(line))
                            .foregroundStyle(Self.color(for: line))
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
            }
            .background(Color(white: 0.11))
            .clipShape(.rect(cornerRadius: 16))
            .padding(.horizontal)
            .overlay {
                if build.isLoadingLog {
                    ProgressView().tint(.white)
                } else if build.log.isEmpty {
                    Text("Tap Log next to a job in Build to see it here.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(40)
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer, prompt: "Find in log")
    }

    private var jobMenu: some View {
        Menu {
            ForEach(build.jobs) { job in
                Button(job.name) { Task { await build.loadLog(for: job) } }
            }
            if let log = build.logJob {
                ShareLink("Share log", item: build.log, subject: Text(log.name))
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Job")
    }

    /// Drops the timestamp GitHub puts on every line.
    private static func clean(_ line: Substring) -> String {
        let text = String(line)
        if text.count > 29, text.dropFirst(10).hasPrefix("T"), text.dropFirst(28).hasPrefix(" ") {
            return String(text.dropFirst(29))
        }
        return text
    }

    private static func color(for line: Substring) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") { return Color(red: 1, green: 0.41, blue: 0.38) }
        if lower.contains("warning") { return Color(red: 1, green: 0.84, blue: 0.04) }
        if line.contains("##[group]") { return Color(red: 0.39, green: 0.82, blue: 1) }
        return Color(white: 0.9)
    }
}
