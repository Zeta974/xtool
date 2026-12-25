import SwiftUI

struct ProjectsView: View {
    @Environment(ProjectStore.self) private var store
    @Environment(BuildController.self) private var build
    @State private var source: Project.Source?
    @State private var language: String?
    @State private var isPrivate: Bool?
    @AppStorage("projects.order") private var order: Order = .recent
    @State private var isAdding = false

    enum Order: String { case recent, name, added }

    var body: some View {
        NavigationStack {
            List {
                if let project = build.project, build.isRunning {
                    Section {
                        BuildBanner(project: project)
                    }
                }
                let shown = shown
                let pinned = shown.filter(\.pinned)
                if !pinned.isEmpty {
                    Section("Pinned") {
                        ForEach(pinned) { ProjectLink(project: $0) }
                    }
                }
                let others = shown.filter { !$0.pinned }
                if !others.isEmpty {
                    Section(order == .recent ? "Recent" : "Projects") {
                        ForEach(others) { ProjectLink(project: $0) }
                    }
                }
            }
            .safeAreaBar(edge: .top) {
                if !store.projects.isEmpty { filters }
            }
            .overlay {
                if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No projects yet", octicon: .repo, size: 44)
                    } description: {
                        Text("Add a repo from your GitHub, or paste any GitHub link.")
                    } actions: {
                        Button("Add project") { isAdding = true }
                            .primaryButton()
                    }
                } else if shown.isEmpty {
                    ContentUnavailableView {
                        Label("No projects match", octicon: .filter, size: 44)
                    } actions: {
                        Button("Clear filters", action: clearFilters)
                    }
                }
            }
            .navigationTitle("Projects")
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: Project.ID.self) { id in
                ProjectDetailView(projectID: id)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add project", octicon: .plus) { isAdding = true }
                }
            }
            .sheet(isPresented: $isAdding) {
                AddProjectView()
            }
        }
    }

    private var shown: [Project] {
        store.projects
            .filter { project in
                (source == nil || project.source == source)
                    && (language == nil || project.language == language)
                    && (isPrivate == nil || project.isPrivate == isPrivate)
            }
            .sorted { first, second in
                switch order {
                case .recent: (first.lastOpenedAt ?? first.addedAt) > (second.lastOpenedAt ?? second.addedAt)
                case .name: first.name.localizedStandardCompare(second.name) == .orderedAscending
                case .added: first.addedAt > second.addedAt
                }
            }
    }

    private var isFiltering: Bool { source != nil || language != nil || isPrivate != nil }

    private func clearFilters() {
        source = nil
        language = nil
        isPrivate = nil
    }

    private var filters: some View {
        ChipBar {
            if isFiltering {
                ChipButton(title: String(localized: "Clear"), octicon: .filter, action: clearFilters)
            }
            ChipMenu(title: "Source", selection: $source, options: [
                ChipOption(nil, String(localized: "All repos")),
                ChipOption(.gitHub, String(localized: "My GitHub")),
                ChipOption(.link, String(localized: "By link")),
            ], octicon: .repo, neutral: .some(nil))
            let languages = Set(store.projects.compactMap(\.language)).sorted()
            if !languages.isEmpty {
                ChipMenu(
                    title: "Language", selection: $language,
                    options: [ChipOption<String?>(nil, String(localized: "Any language"))]
                        + languages.map { ChipOption<String?>($0, $0) },
                    octicon: .code, neutral: .some(nil)
                )
            }
            ChipMenu(title: "Order", selection: $order, options: [
                ChipOption(.recent, String(localized: "Recent")),
                ChipOption(.name, String(localized: "Name")),
                ChipOption(.added, String(localized: "Newly added")),
            ])
            ChipMenu(title: "Visibility", selection: $isPrivate, options: [
                ChipOption(nil, String(localized: "Public and private")),
                ChipOption(false, String(localized: "Public")),
                ChipOption(true, String(localized: "Private")),
            ], octicon: .lock, neutral: .some(nil))
        }
    }
}

private struct ProjectLink: View {
    @Environment(ProjectStore.self) private var store
    var project: Project

    var body: some View {
        NavigationLink(value: project.id) {
            ProjectRow(project: project)
        }
        .swipeActions(edge: .leading) {
            Button(project.pinned ? "Unpin" : "Pin", octicon: project.pinned ? .pinSlash : .pin) {
                store.update(project.id) { $0.pinned.toggle() }
            }
            .tint(Primer.attentionEmphasis)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", octicon: .trash, role: .destructive) {
                store.remove(project.id)
            }
            .tint(Primer.dangerEmphasis)
        }
    }
}

struct ProjectRow: View {
    var project: Project

    var body: some View {
        HStack(spacing: 12) {
            Avatar(owner: project.owner, size: 40, isRound: false)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 0) {
                    Text("\(project.owner)/").foregroundStyle(.secondary)
                    Text(project.name).fontWeight(.semibold).layoutPriority(1)
                }
                .lineLimit(1)
                HStack(spacing: 10) {
                    if let language = project.language { LanguageTag(name: language) }
                    HStack(spacing: 4) {
                        Image(octicon: .gitBranch, size: 13)
                        Text(project.branch).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if project.isPrivate {
                Image(octicon: .lock, size: 14)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Private")
            }
        }
        .padding(.vertical, 2)
    }
}

private struct BuildBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(BuildController.self) private var build
    var project: Project

    var body: some View {
        Button {
            model.tab = .build
        } label: {
            HStack(spacing: 12) {
                ProgressView(value: build.progress)
                    .progressViewStyle(.circular)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Building \(project.name)").font(.headline)
                    Text(build.activity ?? build.currentStepName ?? String(localized: "Starting…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("View").fontWeight(.semibold).foregroundStyle(Primer.accent)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
