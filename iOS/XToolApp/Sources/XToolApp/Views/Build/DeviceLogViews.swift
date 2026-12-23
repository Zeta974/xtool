import Dependencies
import SwiftUI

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
            Label("No device", octicon: .deviceMobile, size: 44)
        } description: {
            Text("Pair this iPhone or another device to see its console and crash logs here.")
        } actions: {
            NavigationLink("Add a device") { DevicesView() }.primaryButton()
        }
    }
}

/// What the device logs, live
struct ConsoleView: View {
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
                    Image(octicon: console.isRunning ? .squareFill : .play).frame(width: 20)
                }
                .primaryButton()
                .accessibilityLabel(console.isRunning ? "Stop" : "Start")
            }
            HStack {
                TextField("Only this process, e.g. MyApp", text: $console.process)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle(isOn: $follows) { Label("Follow", octicon: .moveToBottom) }
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                Button("Clear", octicon: .trash) { console.clear() }
                    .labelStyle(.iconOnly)
                ShareLink(item: console.text) { Image(octicon: .share) }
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
                Image(octicon: .deviceMobile)
                Text(devices.selected.map { devices.name(of: $0.udid) } ?? String(localized: "Choose a device"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(octicon: .chevronDown, size: 13)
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
            .scrollEdgeEffectHidden(true, for: .top)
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

struct CrashLogsView: View {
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
                if isLoading, logs.isEmpty {
                    ProgressView()
                } else if hasLoaded, shown.isEmpty, error == nil {
                    EmptyState("No crash logs", octicon: .verified)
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
        .defaultScrollAnchor(.topLeading, for: .alignment)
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
