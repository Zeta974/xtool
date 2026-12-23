#if canImport(XKit)
import Foundation
import XKit
import XWiFi

/// One run of an app under the debugger.
actor DebugSession {
    private let request: DebugRequest
    private let services: any DeveloperServices
    private let send: @Sendable (DebugEvent) -> Void

    private var debugger: ProcessDebugger?
    private let symbols: AppSymbols?
    private var images: [LoadedImage] = []
    private var stop: DebugStop?
    /// We paused the app only to look at something.
    private var isBriefPause = false
    private var isEnding = false

    init(request: DebugRequest, services: any DeveloperServices, send: @escaping @Sendable (DebugEvent) -> Void) {
        self.request = request
        self.services = services
        self.send = send
        symbols = request.target.build.map { AppSymbols(app: URL.homeDirectory.appendingPathComponent($0)) }
    }

    func run(_ commands: AsyncStream<DebugCommand>, log: AsyncThrowingStream<String, any Error>?) async throws {
        try await Self.prepare(services) { self.send(.stage($0, progress: $1)) }
        if let apps = try? await services.apps(), !apps.contains(where: { $0.bundleID == request.target.bundleID }) {
            throw BuildLibrary.Failure(errorDescription: String(localized: """
            \(request.target.name) can't be debugged on this device. Either it isn't installed, or it comes from \
            TestFlight or the App Store: iOS only lets a debugger into apps signed for development. If you have \
            its .ipa, install it with xtool.
            """))
        }
        send(.stage(String(localized: "Opening \(request.target.name)"), progress: nil))
        let app = try await services.launch(bundleID: request.target.bundleID, stopped: true)
        defer { app.output.close() }
        let debugger = try await services.debugger()
        self.debugger = debugger
        try await debugger.attach(to: app.pid)
        send(.started(pid: app.pid))

        let output = Task { await self.readOutput(app.output) }
        let metrics = Task { await self.readMetrics(of: app.pid) }
        let system = Task { await self.readLog(log, of: app.pid) }
        let typed = Task { for await command in commands { await self.handle(command) } }
        defer { for task in [output, metrics, system, typed] { task.cancel() } }

        try await debugger.resume()
        await withTaskCancellationHandler {
            for await event in debugger.events where await handle(event) { break }
        } onCancel: {
            Task { try? await debugger.kill() }
        }
        // What it printed last may still be on its way.
        try? await Task.sleep(for: .milliseconds(200))
    }

    // MARK: - Before the app opens

    /// Makes sure that the device has what Xcode calls developer services.
    static func prepare(
        _ services: any DeveloperServices, stage: @escaping @Sendable (String, Double?) -> Void
    ) async throws {
        stage(String(localized: "Connecting"), nil)
        let status = try await services.status()
        guard status.developerMode else {
            throw BuildLibrary.Failure(errorDescription: String(localized: """
            Developer Mode is off. Turn it on in Settings › Privacy & Security › Developer Mode on the device.
            """))
        }
        guard !status.mounted else { return }
        let folder = try await downloadImage { stage(String(localized: "Downloading Apple's developer disk image"), $0) }
        stage(String(localized: "Mounting the developer disk image"), 0)
        try await services.mountImage(in: folder) { stage(String(localized: "Mounting the developer disk image"), $0) }
    }

    /// Gets the image once: iOS may delete it when space is short.
    private static func downloadImage(progress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        let folder = URL.cachesDirectory.appendingPathComponent("DeveloperDiskImage", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in DeveloperDiskImage.files {
            let file = folder.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            progress(nil)
            let source = DeveloperDiskImage.source.appendingPathComponent(name)
            let (download, response) = try await URLSession.shared.download(from: source)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try FileManager.default.moveItem(at: download, to: file)
        }
        return folder
    }

    // MARK: - While it runs

    private func readOutput(_ socket: DeviceSocket) async {
        // Characters and lines can be cut between two pieces.
        var pending = Data()
        for await chunk in socket.chunks {
            pending += chunk
            guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else { continue }
            send(.output(String(decoding: pending[...end], as: UTF8.self)))
            pending = Data(pending[pending.index(after: end)...])
        }
        if !pending.isEmpty { send(.output(String(decoding: pending, as: UTF8.self))) }
    }

    private func readMetrics(of pid: UInt32) async {
        do {
            for try await sample in try await services.metrics(of: pid) {
                send(.metrics(cpu: sample.cpu, memory: sample.memory))
            }
        } catch {
            guard !Task.isCancelled, !isEnding else { return }
            send(.answer(String(localized: "CPU and memory aren't available: \(error.userMessage)")))
        }
    }

    private func readLog(_ log: AsyncThrowingStream<String, any Error>?, of pid: UInt32) async {
        guard let log else { return }
        do {
            for try await line in log {
                let entry = LogEntry(id: 0, syslog: line)
                if entry.pid == Int(pid) { send(.system(entry)) }
            }
        } catch {
            // The debugger goes on without it.
        }
    }

    /// True when the app has ended.
    private func handle(_ event: ProcessDebugger.Event) async -> Bool {
        switch event {
        case .output(let text):
            send(.output(text))
        case .stopped(let stop):
            self.stop = stop
            if isBriefPause {
                isBriefPause = false
            } else if !isEnding {
                await report(stop)
            }
        case .exited(let code):
            send(.ended(String(localized: "The app ended (\(code)).")))
            return true
        case .lost:
            send(.ended(isEnding
                ? String(localized: "The app was closed.")
                : String(localized: "The connection to the app was lost. The app goes on without the debugger.")))
            return true
        }
        return false
    }

    private func report(_ stop: DebugStop) async {
        let frames = await (try? frames(of: stop)) ?? []
        var isAtBreakpoint = false
        if let thread = stop.thread { isAtBreakpoint = await (try? debugger?.isAtBreakpoint(thread)) ?? false }
        let isCrash = stop.isCrash && !isAtBreakpoint
        let title = if isAtBreakpoint {
            String(localized: "Paused at breakpoint")
        } else if isCrash {
            [stop.title, stop.description].compactMap { $0 }.joined(separator: ": ")
        } else {
            String(localized: "Paused")
        }
        send(.paused(DebugPause(title: title, isCrash: isCrash, frames: frames)))
        if isCrash { send(.answer(Self.text(of: frames))) }
    }

    // MARK: - Commands

    private func handle(_ command: DebugCommand) async {
        do {
            switch command {
            case .pause: try await debugger?.pause()
            case .resume: try await resume()
            case .stop: await end()
            case .line(let text): try await run(text.trimmingCharacters(in: .whitespaces))
            }
        } catch {
            send(.answer(error.userMessage))
        }
    }

    private func resume() async throws {
        try await debugger?.resume()
        send(.resumed)
    }

    private func end() async {
        isEnding = true
        // The connection may end before the answer; the events tell when the app is gone.
        try? await debugger?.kill()
    }

    private func run(_ line: String) async throws {
        let words = line.split(separator: " ").map(String.init)
        let argument = words.last ?? ""
        switch words.first {
        case nil: break
        case "c", "continue": try await resume()
        case "pause", "interrupt", "process": try await debugger?.pause()
        case "kill", "quit", "q": await end()
        case "bt": try await whilePaused { try await self.send(.answer(Self.text(of: self.frames(of: self.stop)))) }
        case "b", "breakpoint", "br":
            if words.contains("delete") {
                try await whilePaused { try await self.debugger?.removeBreakpoints() }
                send(.answer(String(localized: "All breakpoints are gone.")))
            } else {
                try await whilePaused { try await self.addBreakpoint(argument) }
            }
        case "image":
            try await whilePaused {
                try await self.loadImages()
                self.send(.answer(self.images.map { "0x\(String($0.address, radix: 16)) \($0.path)" }.joined(separator: "\n")))
            }
        case "p", "po", "e", "expr", "expression", "v", "frame":
            send(.answer(String(localized: """
            Showing variables needs Apple's LLDB with its Swift compiler, which xtool doesn't have on the iPhone yet.
            """)))
        default:
            send(.answer(String(localized: """
            bt: where the app is
            b File.swift:12: pause at a line
            b delete: remove all breakpoints
            c: go on
            pause: pause the app
            kill: end the app
            image list: the loaded libraries
            """)))
        }
    }

    /// Pauses the app for a moment if it runs.
    private func whilePaused(_ body: () async throws -> Void) async throws {
        guard let debugger else { return }
        let wasRunning = await debugger.isRunning
        if wasRunning {
            isBriefPause = true
            try await debugger.pause()
            for _ in 0..<60 where isBriefPause { try await Task.sleep(for: .milliseconds(50)) }
            guard !isBriefPause else {
                isBriefPause = false
                throw BuildLibrary.Failure(errorDescription: String(localized: "The app couldn't be paused."))
            }
        }
        do {
            try await body()
        } catch {
            if wasRunning { try? await debugger.resume() }
            throw error
        }
        if wasRunning { try await debugger.resume() }
    }

    private func addBreakpoint(_ place: String) async throws {
        let parts = place.split(separator: ":")
        guard parts.count == 2, let line = Int(parts[1]) else {
            send(.answer(String(localized: "Type the file and the line, e.g. b ContentView.swift:12.")))
            return
        }
        guard let symbols else {
            send(.answer(String(localized: "Breakpoints need an app that was built here.")))
            return
        }
        try await loadImages()
        var count = 0
        for image in images where Self.isInApp(image) {
            for offset in symbols.offsets(ofLine: line, in: String(parts[0]), image: Self.path(in: image)) {
                try await debugger?.addBreakpoint(at: image.address + offset)
                count += 1
            }
        }
        send(.answer(count == 0
            ? String(localized: "There's no code at \(place).")
            : String(localized: "The app will pause at \(place).")))
    }

    // MARK: - Where the app is

    private func loadImages() async throws {
        guard let debugger else { return }
        images = try await debugger.images()
    }

    private func frames(of stop: DebugStop?) async throws -> [DebugFrame] {
        guard let debugger, let thread = stop?.thread else { return [] }
        // Libraries can be loaded at any time. The addresses alone are still better than nothing.
        try? await loadImages()
        return try await debugger.callStack(of: thread).enumerated().map { index, address in
            // Outer functions go on after the call; it's the call that's interesting.
            frame(at: index == 0 ? address : address - 1)
        }
    }

    private func frame(at address: UInt64) -> DebugFrame {
        guard let image = images.image(at: address) else {
            return DebugFrame(image: "???", function: "0x\(String(address, radix: 16))", isInApp: false)
        }
        let offset = address - image.address
        let isInApp = Self.isInApp(image)
        let place = isInApp ? symbols?.place(in: Self.path(in: image), offset: offset) : nil
        return DebugFrame(
            image: image.name, function: place?.function ?? "\(image.name) + \(offset)",
            file: place?.file, line: place?.line, isInApp: isInApp
        )
    }

    private static func isInApp(_ image: LoadedImage) -> Bool { image.path.contains("/Bundle/Application/") }

    /// Where the file is inside the .app
    private static func path(in image: LoadedImage) -> String {
        image.path.range(of: ".app/").map { String(image.path[$0.upperBound...]) } ?? image.name
    }

    private static func text(of frames: [DebugFrame]) -> String {
        frames.enumerated().map { index, frame in
            let place = frame.file == nil ? "" : " at \(frame.place)"
            return "#\(index) \(frame.isInApp ? "" : "\(frame.image) ")\(frame.function)\(place)"
        }
        .joined(separator: "\n")
    }
}
#endif
