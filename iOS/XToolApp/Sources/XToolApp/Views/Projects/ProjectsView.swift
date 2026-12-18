import SwiftUI

struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProjectStore.self) private var store
    @Environment(BuildController.self) private var build
    @State private var filter: Filter = .all
    @State private var isAdding = false

    enum Filter: Hashable { case all, gitHub, link }

    private func matches(_ project: Project) -> Bool {
        switch filter {
        case .all: true
        case .gitHub: project.source == .gitHub
        case .link: project.source == .link
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $filter) {
                    Text("All").tag(Filter.all)
                    Text("My GitHub").tag(Filter.gitHub)
                    Text("By link").tag(Filter.link)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                if let project = build.project, build.isRunning {
                    Section {
                        BuildBanner(project: project)
                    }
                }

                let pinned = store.pinned.filter(matches)
                if !pinned.isEmpty {
                    Section("Pinned") {
                        ForEach(pinned) { ProjectLink(project: $0) }
                    }
                }
                let recent = store.recent.filter(matches)
                if !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent) { ProjectLink(project: $0) }
                    }
                }
            }
            .overlay {
                if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No projects yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Add a repo from your GitHub, or paste any GitHub link.")
                    } actions: {
                        Button("Add project") { isAdding = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Projects")
            .navigationDestination(for: Project.ID.self) { id in
                ProjectDetailView(projectID: id)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add project", systemImage: "plus") { isAdding = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            .sheet(isPresented: $isAdding) {
                AddProjectView()
            }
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
            Button(project.pinned ? "Unpin" : "Pin", systemImage: project.pinned ? "pin.slash" : "pin") {
                store.update(project.id) { $0.pinned.toggle() }
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "trash", role: .destructive) {
                store.remove(project.id)
            }
        }
    }
}

struct ProjectRow: View {
    var project: Project

    var body: some View {
        HStack(spacing: 12) {
            ProjectBadge(name: project.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.headline)
                Text("\(project.fullName) · \(project.branch)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if project.isPrivate {
                Image(systemName: "lock.fill")
                    .font(.caption)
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
                    Text(build.currentStepName ?? String(localized: "Waiting for a runner"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("View").fontWeight(.semibold).foregroundStyle(.tint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
