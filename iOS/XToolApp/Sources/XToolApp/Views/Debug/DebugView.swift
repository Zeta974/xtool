import SwiftUI

/// Everything about apps that run: the debugger, the device's console and its crash logs.
struct DebugView: View {
    enum Pane: Hashable { case debugger, console, crashes }

    @Environment(DeviceController.self) private var devices
    @State private var pane: Pane = .debugger
    @State private var queries: [Pane: String] = [:]

    private var query: Binding<String> {
        Binding { [pane] in queries[pane] ?? "" } set: { [pane] in queries[pane] = $0 }
    }

    private var searchPrompt: LocalizedStringKey? {
        guard !devices.paired.isEmpty else { return nil }
        return switch pane {
        case .debugger: nil
        case .console: "Find in console"
        case .crashes: "App or file name"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if devices.paired.isEmpty {
                    NoDeviceView()
                } else {
                    switch pane {
                    case .debugger: DebuggerView(showCrashes: { pane = .crashes })
                    case .console: ConsoleView(query: query.wrappedValue)
                    case .crashes: CrashLogsView(query: query.wrappedValue)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .top) {
                VStack(spacing: 6) {
                    if let searchPrompt {
                        SearchField(prompt: searchPrompt, text: query).padding(.horizontal)
                    }
                    ChipBar {
                        ChipPicker(selection: $pane, options: [
                            ChipOption(.debugger, String(localized: "Debugger"), .bug),
                            ChipOption(.console, String(localized: "Console"), .terminal),
                            ChipOption(.crashes, String(localized: "Crash logs"), .alert),
                        ])
                    }
                }
            }
            .navigationTitle("Debug")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }
}

/// The app that runs, how much it uses, and what it says.
private struct DebuggerView: View {
    var showCrashes: () -> Void
    @Environment(DebugController.self) private var debug

    var body: some View {
        VStack(spacing: 12) {
            StatusCard()
            HStack(spacing: 10) {
                MetricCard(title: "CPU", value: debug.cpu.map { "\(Int($0.rounded())) %" })
                MetricCard(title: "Memory", value: debug.memory.map { Self.megabytes($0) })
                Button(action: showCrashes) {
                    MetricCard(title: "Crashes", value: "\(debug.crashes)", isAlert: debug.crashes > 0)
                }
                .buttonStyle(.plain)
            }
            DebugLog()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    /// As Xcode counts: 1 MB is 1024 × 1024 bytes there.
    private static func megabytes(_ bytes: Double) -> String {
        "\((bytes / 1_048_576).formatted(.number.precision(.fractionLength(bytes < 104_857_600 ? 1 : 0)))) MB"
    }
}

private struct StatusCard: View {
    @Environment(DebugController.self) private var debug
    @Environment(DeviceController.self) private var devices
    @State private var isChoosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
                Button { isChoosing = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                            if !debug.isActive { Image(octicon: .chevronDown, size: 13) }
                        }
                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(debug.isActive)
                buttons
            }
            if case .starting(_, let progress?) = debug.state {
                ProgressView(value: min(max(progress, 0), 1)).tint(Primer.accent)
            }
            if let error = debug.error {
                Label(verbatim: error, octicon: .alert)
                    .font(.footnote)
                    .foregroundStyle(Primer.attention)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
        .sheet(isPresented: $isChoosing) { TargetList() }
    }

    private var color: Color {
        switch debug.state {
        case .idle: Primer.muted
        case .starting, .paused: Primer.attention
        case .running: Primer.success
        }
    }

    private var title: String {
        guard let name = debug.target?.name else { return String(localized: "Choose an app") }
        return switch debug.state {
        case .idle: name
        case .starting: String(localized: "Starting \(name)")
        case .running: String(localized: "\(name) is running")
        case .paused: String(localized: "\(name) is paused")
        }
    }

    private var detail: String {
        let device = devices.selected.map { devices.name(of: $0.udid) } ?? String(localized: "No device")
        return switch debug.state {
        case .idle: device
        case .starting(let stage, _): stage
        case .running, .paused: String(localized: "\(device) · debugger attached")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch debug.state {
        case .idle:
            RoundButton(title: "Open the app", color: Primer.successEmphasis) {
                debug.start(devices: devices)
            } icon: {
                Image(octicon: .triangleRight, size: 28)
            }
            .disabled(debug.target == nil)
        case .starting:
            ProgressView()
            stopButton
        case .running:
            RoundButton(title: "Pause", color: Primer.neutralEmphasis) {
                debug.send(.pause)
            } icon: {
                Image(octicon: .pause, size: 20)
            }
            stopButton
        case .paused:
            RoundButton(title: "Continue", color: Primer.successEmphasis) {
                debug.send(.resume)
            } icon: {
                Image(octicon: .triangleRight, size: 28)
            }
            stopButton
        }
    }

    private var stopButton: some View {
        RoundButton(title: "Stop", color: Primer.dangerEmphasis) {
            debug.stop()
        } icon: {
            Image(octicon: .squareFill)
        }
    }
}

private struct RoundButton<Icon: View>: View {
    var title: LocalizedStringKey
    var color: Color
    var action: () -> Void
    @ViewBuilder var icon: Icon
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            icon
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color.opacity(isEnabled ? 1 : 0.4), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct MetricCard: View {
    var title: LocalizedStringKey
    /// Nil while it isn't known
    var value: String?
    var isAlert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value ?? "–")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isAlert ? Primer.danger : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}

/// What the app prints and logs, with a line for commands below.
private struct DebugLog: View {
    enum Filter: Hashable { case all, app, system, errors, network }

    @Environment(DebugController.self) private var debug
    @State private var filter: Filter = .all
    @State private var command = ""
    @FocusState private var isTyping: Bool

    private var lines: [LogEntry] {
        debug.log.filter { entry in
            switch filter {
            case .all: true
            case .app: entry.channel == .app || entry.channel == .debugger
            case .system: entry.channel == .system
            case .errors: entry.kind == .error
            case .network: entry.channel == .network
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                pill("All", .all)
                pill("App", .app)
                pill("System", .system)
                pill("Errors", .errors)
                pill("Network", .network)
                Spacer(minLength: 0)
                Menu {
                    ShareLink(item: debug.text) { Label("Share", octicon: .share) }
                    Button("Clear", octicon: .trash) { debug.clear() }
                } label: {
                    Image(octicon: .kebabHorizontal).frame(width: 28, height: 28).contentShape(.rect)
                }
                .foregroundStyle(Primer.muted)
                .disabled(debug.log.isEmpty)
                .accessibilityLabel("More")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            log
            Divider()
            prompt
        }
        .logBackground()
        .clipShape(.rect(cornerRadius: 16))
    }

    private func pill(_ title: LocalizedStringKey, _ value: Filter) -> some View {
        Button { filter = value } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(filter == value ? Color.white : Primer.muted)
                .padding(.horizontal, 9)
                .frame(minHeight: 28)
                .background(filter == value ? Primer.accentEmphasis : Color.white.opacity(0.08), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    private var log: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(lines) { LogLine(entry: $0) }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(12)
            }
            .scrollEdgeEffectHidden(true, for: .all)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: lines.last?.id) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
        .overlay {
            if debug.log.isEmpty {
                Text("Open an app to see what it prints, here and as it happens.")
                    .font(.footnote)
                    .foregroundStyle(Primer.muted)
                    .multilineTextAlignment(.center)
                    .padding(30)
            }
        }
    }

    private var prompt: some View {
        HStack(spacing: 8) {
            Text(verbatim: "(lldb)").foregroundStyle(Primer.codeFunction)
            TextField("bt, b File.swift:12, help", text: $command)
                .focused($isTyping)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit {
                    guard !command.isEmpty else { return }
                    debug.send(.line(command))
                    command = ""
                    isTyping = true
                }
        }
        .font(.system(size: 13, design: .monospaced))
        .padding(12)
        .disabled(debug.state != .running && debug.state != .paused)
    }
}

/// The apps that can be debugged, and the device they're on.
private struct TargetList: View {
    @Environment(DebugController.self) private var debug
    @Environment(DeviceController.self) private var devices
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DevicePicker().disabled(debug.isLoadingApps)
                }
                Section {
                    if let error = debug.error {
                        ErrorRow(message: error) { await debug.loadApps(devices: devices) }
                    }
                    ForEach(debug.apps, id: \.bundleID) { app in
                        Button {
                            debug.choose(app)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if app.bundleID == debug.target?.bundleID { Image(octicon: .check) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    if debug.isLoadingApps { ProgressView().frame(maxWidth: .infinity) }
                } header: {
                    Text("Apps signed for development")
                } footer: {
                    Text("Apps from the App Store can't be debugged. Lines of code show for apps built in xtool.")
                }
            }
            .navigationTitle("Choose an app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task(id: devices.selectedUDID) { await debug.loadApps(devices: devices) }
        }
        .presentationDetents([.medium, .large])
    }
}
