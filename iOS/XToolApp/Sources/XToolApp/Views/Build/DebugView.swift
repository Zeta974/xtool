import Dependencies
import SwiftUI

/// The Debug pane: the last build's log, the device's live console, or its crash logs.
struct DebugView: View {
    enum Source: String, CaseIterable, Identifiable {
        case build, console, crashes
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .build: "Build log"
            case .console: "Console"
            case .crashes: "Crash logs"
            }
        }
    }

    @AppStorage("debug.source") private var source: Source = .console

    var body: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $source) {
                ForEach(Source.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            switch source {
            case .build: LogView()
            case .console: ConsoleView()
            case .crashes: CrashLogsView()
            }
        }
    }
}

/// Which device to read from, for the console and crash logs.
private struct DevicePicker: View {
    @Environment(DeviceController.self) private var devices

    var body: some View {
        @Bindable var devices = devices
        Picker("Device", selection: $devices.selectedUDID) {
            ForEach(devices.paired) { device in
                Text(devices.name(of: device.udid)).tag(Optional(device.udid))
            }
        }
    }
}

private struct NoDeviceView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No device", systemImage: "iphone.slash")
        } description: {
            Text("Pair this iPhone or another device to see its console and crash logs here.")
        } actions: {
            NavigationLink("Add a device") { DevicesView() }.buttonStyle(.borderedProminent)
        }
    }
}

private struct ConsoleView: View {
    @Environment(ConsoleController.self) private var console
    @Environment(DeviceController.self) private var devices
    @State private var query = ""
    @State private var follows = true

    private var lines: [ConsoleController.Line] {
        query.isEmpty ? console.lines : console.lines.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        if devices.paired.isEmpty {
            NoDeviceView()
        } else {
            VStack(spacing: 8) {
                controls
                log
            }
            .padding(.vertical, 8)
            .searchable(text: $query, placement: .navigationBarDrawer, prompt: "Find in console")
        }
    }

    private var controls: some View {
        @Bindable var console = console
        return VStack(spacing: 8) {
            HStack {
                deviceMenu
                Button {
                    if console.isRunning { console.stop() } else { console.start(devices: devices) }
                } label: {
                    Image(systemName: console.isRunning ? "stop.fill" : "play.fill").frame(width: 20)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(console.isRunning ? "Stop" : "Start")
            }
            HStack {
                TextField("Only this process, e.g. MyApp", text: $console.process)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("Follow", systemImage: "arrow.down.to.line", isOn: $follows)
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                Button("Clear", systemImage: "trash") { console.clear() }
                    .labelStyle(.iconOnly)
                ShareLink(item: console.text) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share console")
                    .disabled(console.lines.isEmpty)
            }
        }
        .padding(.horizontal)
    }

    /// A picker's own menu label wraps long names; this one takes the row and stays on one line.
    private var deviceMenu: some View {
        Menu {
            DevicePicker().pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "iphone")
                Text(devices.selected.map { devices.name(of: $0.udid) } ?? String(localized: "Choose a device"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(.rect)
        }
        .disabled(console.isRunning)
    }

    private var log: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        Text(line.text)
                            .foregroundStyle(Self.color(for: line.text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
            }
            .onChange(of: lines.last?.id) { _, last in
                if follows, let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .background(Color(white: 0.11))
        .clipShape(.rect(cornerRadius: 16))
        .padding(.horizontal)
        .overlay {
            if console.lines.isEmpty { placeholder }
        }
    }

    private var placeholder: some View {
        Group {
            if let error = console.error {
                Text(error)
            } else if let step = devices.step {
                ConnectionStepLabel(step: step)
            } else if console.isRunning {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("Waiting for messages…")
                }
            } else {
                Text("Tap play to see what the device logs, live. print() output only shows in a debugger.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.8))
        .multilineTextAlignment(.center)
        .padding(40)
    }

    private static func color(for line: String) -> Color {
        if line.contains("<Error>") || line.contains("<Fault>") { return Color(red: 1, green: 0.41, blue: 0.38) }
        if line.contains("<Warning>") { return Color(red: 1, green: 0.84, blue: 0.04) }
        return Color(white: 0.9)
    }
}

private struct CrashLogsView: View {
    @Environment(DeviceController.self) private var devices
    @Dependency(\.devices) private var client
    @State private var logs: [CrashLog] = []
    @State private var query = ""
    @State private var error: String?
    @State private var isLoading = false
    @State private var hasLoaded = false

    private var shown: [CrashLog] {
        query.isEmpty ? logs : logs.filter { $0.path.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        if devices.paired.isEmpty {
            NoDeviceView()
        } else {
            List {
                Section {
                    DevicePicker().disabled(isLoading)
                }
                if let step = devices.step {
                    ConnectionStepLabel(step: step)
                }
                if let error {
                    ErrorRow(message: error) { await load() }
                }
                ForEach(shown) { log in
                    NavigationLink {
                        CrashLogView(log: log, udid: devices.selectedUDID ?? "")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(log.process)
                            Text(log.date?.formatted(date: .abbreviated, time: .standard) ?? log.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if isLoading, logs.isEmpty, devices.step == nil {
                    ProgressView()
                } else if hasLoaded, shown.isEmpty, error == nil {
                    ContentUnavailableView("No crash logs", systemImage: "checkmark.seal")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer, prompt: "App or file name")
            .refreshable { await load() }
            .task(id: devices.selectedUDID) { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer {
            isLoading = false
            hasLoaded = true
        }
        do {
            let udid = try await devices.prepareSelected()
            logs = try await client.crashLogs(udid)
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            logs = []
            self.error = error.userMessage
            if let udid = devices.selectedUDID { devices.markLost(udid) }
        }
    }
}

private struct CrashLogView: View {
    @Dependency(\.devices) private var client
    var log: CrashLog
    var udid: String
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            if let error {
                ErrorRow(message: error) { await load() }.padding()
            }
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .padding()
        }
        .overlay {
            if text.isEmpty, error == nil { ProgressView() }
        }
        .navigationTitle(log.process)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: text, preview: SharePreview(log.path)).disabled(text.isEmpty)
        }
        .task { await load() }
    }

    private func load() async {
        do {
            text = try await client.readCrashLog(log, udid)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }
}
