import Foundation
import os
#if canImport(XKit)
import XKit

extension BuildEngine {
    /// Gets the project from GitHub and builds it with ``BuildLibrary``.
    static let swiftBuild = BuildEngine(
        isAvailable: { BuildLibrary.isIncluded },
        projectFiles: { await files(of: $0) },
        targets: { await targets(of: $0) },
        builtApp: { await builtApp(of: $0) },
        commit: { SourceCheckout(project: $0).commit },
        canContinue: { await canContinue($0) },
        build: { request in
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        try await run(request) { continuation.yield($0) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    )

    @concurrent
    private static func files(of project: Project) async -> [String] {
        ProjectFiles.find(in: SourceCheckout(project: project).folder)
    }

    @concurrent
    private static func targets(of project: Project) async -> [AppTarget.Summary] {
        let folder = SourceCheckout(project: project).folder
        let files = ProjectFiles.find(in: folder)
        guard let file = files.first(where: { $0 == project.projectFile }) ?? (files.count == 1 ? files.first : nil)
        else { return [] }
        return AppTarget.find(in: xcodeProject(for: folder.appendingPathComponent(file))).map(\.summary)
    }

    /// Itself, or what XcodeGen made from it in an earlier build
    private static func xcodeProject(for file: URL) -> URL {
        ["yml", "yaml"].contains(file.pathExtension) ? AppTarget.generatedProject(for: file) ?? file : file
    }

    @concurrent
    private static func builtApp(of project: Project) async -> BuiltApp? {
        let checkout = SourceCheckout(project: project)
        let projects = project.projectFile.map { [$0] } ?? ProjectFiles.find(in: checkout.folder)
        let apps = projects.flatMap { file in
            let output = checkout.folder.appendingPathComponent(file).deletingLastPathComponent()
                .appendingPathComponent(outputFolder, isDirectory: true)
            let files = try? FileManager.default.contentsOfDirectory(
                at: output, includingPropertiesForKeys: [.contentModificationDateKey]
            )
            return (files ?? []).filter { $0.pathExtension == "app" }
        }
        func date(_ app: URL) -> Date {
            (try? app.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return apps.max { date($0) < date($1) }.map { BuiltApp(url: $0, commit: checkout.commit) }
    }

    @concurrent
    private static func canContinue(_ project: Project) async -> Bool {
        let folder = SourceCheckout(project: project).folder
        let files = ProjectFiles.find(in: folder)
        guard let file = files.first(where: { $0 == project.projectFile }) ?? files.first else { return false }
        return DerivedData(for: folder.appendingPathComponent(file)).canContinue
    }

    /// Where the apps go, next to the project
    fileprivate static let outputFolder = "xtool"

    @concurrent
    private static func run(_ request: BuildRequest, send: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let project = request.project
        let checkout = SourceCheckout(project: project)
        let source = try await step("source", String(localized: "Get the code from GitHub"), send) {
            let isNew = try await checkout.update(to: project.branch, of: project.fullName)
            return (checkout.folder, isNew ? nil : String(localized: "Nothing new since the last build"))
        }

        let choices = ProjectFiles.find(in: source)
        guard let file = choices.first(where: { $0 == project.projectFile })
            ?? (choices.count == 1 ? choices.first : nil)
        else {
            if choices.isEmpty { throw BuildLibrary.Failure(errorDescription: String(localized: """
            There's no Xcode project, workspace, XcodeGen project.yml or xtool.yml in this repo.
            """)) }
            send(.choices(choices))
            return
        }
        if FileManager.default.fileExists(atPath: source.appendingPathComponent(".gitmodules").path) {
            send(.log("warning: This repo has submodules. Their files aren't downloaded.\n"))
        }

        let url = source.appendingPathComponent(file)
        try PackageState.correctPaths(in: source, project: url.deletingLastPathComponent())
        let certificates = await AccountController.savedCertificates()
        let metal = try await findMetal(for: source, sdk: request.sdk, certificates: certificates, send: send)
        let phases = BuildPhases(send: send)
        let memory = ByteCountFormatStyle(style: .memory).format(Int64(os_proc_available_memory()))
        send(.log("Memory that iOS lets xtool use: \(memory)\n"))
        phases.enter("read", String(localized: "Read \(file)"))
        let app: URL?
        do {
            app = try await build(url, request, metal: metal, certificates: certificates, phases: phases, send: send)
            phases.end(failed: false)
        } catch {
            phases.end(failed: true)
            throw error
        }
        if let app { send(.built(app)) }
    }

    /// Returns nil if the person has to pick an app first.
    private static func build(
        _ url: URL, _ request: BuildRequest, metal: MetalCompiler?, certificates: [Data], phases: BuildPhases,
        send: @escaping @Sendable (BuildEvent) -> Void
    ) async throws -> URL? {
        let library = try BuildLibrary()
        let compiler = try await findCompiler(for: request.sdk, certificates: certificates, send: send)
        try BuildLibrary.checkCompiler(compiler)
        let toolchain = request.sdk.bundle.appendingPathComponent("Developer/Toolchains/XcodeDefault.xctoolchain")
        try CompilerFeatures.write(isNewerCompiler: needsOtherCompiler(request.sdk), to: toolchain)
        let jobs = CompileJobs.count
        send(.log("Compilers at the same time: up to \(jobs)\n"))
        try ToolchainSettings.write(jobs: jobs, to: toolchain)
        try DerivedData(for: url).prepare()
        let resources = URL.cachesDirectory.appendingPathComponent("SwiftBuildResources", isDirectory: true)
        try BuildResources.prepare(from: BuildLibrary.resources, in: resources)
        func compile(_ project: URL, scheme: String?) async throws -> URL {
            let root = url.deletingLastPathComponent()
            let product = try await library.build(.init(
                project: project.path,
                root: root.path,
                scheme: scheme,
                configuration: request.configuration.rawValue.lowercased(),
                output: root.appendingPathComponent(outputFolder, isDirectory: true).path,
                configurationDirectory: request.sdk.folder.path,
                compiler: compiler,
                metal: metal?.program.path,
                resources: resources.path,
                jobs: jobs
            ), sign: { library in
                // Only projects with Swift packages come here.
                try RunningAppSigner(certificates: certificates).sign(library: library)
            }, log: { data in
                phases.receive(String(decoding: data, as: UTF8.self))
            })
            let app = URL(fileURLWithPath: product.app, isDirectory: true)
            let entitlements = try BuiltEntitlements.add(
                to: app, from: DerivedData(for: url).folder, configuration: request.configuration.rawValue
            )
            for (bundle, names) in entitlements.sorted(by: { $0.key < $1.key }) {
                send(.log("Entitlements of \(bundle): \(names.joined(separator: ", "))\n"))
            }
            return app
        }
        func compile(oneOf targets: [AppTarget], in project: URL) async throws -> URL? {
            guard let target = targets.first(where: { $0.name == request.project.target })
                ?? (targets.count == 1 ? targets.first : nil)
            else {
                send(.targets(targets.map(\.summary)))
                return nil
            }
            send(.log("Building the app \(target.name)\n"))
            return try await compile(project, scheme: target.writeScheme())
        }

        let targets = AppTarget.find(in: url)
        if targets.count > 1 { return try await compile(oneOf: targets, in: url) }
        do {
            return try await compile(url, scheme: nil)
        } catch let error as BuildLibrary.Failure
            where error.errorDescription?.contains("Expected one application target") == true {
            // The others are for a Mac or a watch, or XcodeGen only made the project now.
            let project = xcodeProject(for: url)
            let targets = AppTarget.find(in: project)
            guard !targets.isEmpty else { throw error }
            return try await compile(oneOf: targets, in: project)
        }
    }

    /// The library with the compiler that can read the SDK
    private static func findCompiler(
        for sdk: InstalledSDK, certificates: [Data], send: @escaping @Sendable (BuildEvent) -> Void
    ) async throws -> String {
        guard needsOtherCompiler(sdk) else { return BuildLibrary.file("XToolCompiler").path }
        if !DownloadedCompiler.isInstalled { send(.log("Downloading the compiler for the SDK of \(sdk.name)…\n")) }
        try await DownloadedCompiler.prepare(for: sdk, certificates: certificates)
        return DownloadedCompiler.library.path
    }

    /// Apple's Metal compiler, signed for this app. Projects without shaders only get it if it's here,
    /// because their packages may have some.
    private static func findMetal(
        for source: URL, sdk: InstalledSDK, certificates: [Data], send: @escaping @Sendable (BuildEvent) -> Void
    ) async throws -> MetalCompiler? {
        guard MetalCompiler.isAvailable else { return nil }
        if let compiler = MetalCompiler.installed(for: sdk) {
            try await compiler.sign(certificates: certificates)
            return compiler
        }
        guard MetalCompiler.isNeeded(for: source) else { return nil }
        let title = String(localized: "Get Apple's Metal compiler")
        return try await step("metal", title, send) {
            let last = OSAllocatedUnfairLock(initialState: "")
            let compiler = try await MetalCompiler.install(for: sdk) { progress in
                let text = progress.text
                // The numbers change more often than their text does.
                guard last.withLock({ last in defer { last = text }; return last != text }) else { return }
                send(.step(BuildStep(id: "metal", title: title, state: .running, detail: text)))
            }
            try await compiler.sign(certificates: certificates)
            return (compiler, detail: nil)
        }
    }

    private static func step<Output>(
        _ id: String, _ title: String,
        _ send: @Sendable (BuildEvent) -> Void,
        _ work: () async throws -> (Output, detail: String?)
    ) async throws -> Output {
        send(.step(BuildStep(id: id, title: title, state: .running)))
        do {
            let (output, detail) = try await work()
            send(.step(BuildStep(id: id, title: title, state: .done, detail: detail)))
            return output
        } catch {
            send(.step(BuildStep(id: id, title: title, state: .failed)))
            throw error
        }
    }
}

/// Turns what the build library prints into steps and lines for the log.
private final class BuildPhases: Sendable {
    private struct State {
        var current: BuildStep?
        /// The library said which phase it's in: newer ones do.
        var hasPhases = false
        var targets: Set<String> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let send: @Sendable (BuildEvent) -> Void

    init(send: @escaping @Sendable (BuildEvent) -> Void) { self.send = send }

    func receive(_ text: String) {
        if let phase = BuildPhaseLine(text) {
            state.withLock { state in
                if !state.hasPhases { finish(&state, as: .done) }
                state.hasPhases = true
            }
            send(.step(BuildStep(id: phase.id, title: phase.title, state: phase.state)))
        } else if let progress = BuildProgress(text) {
            if !state.withLock({ $0.hasPhases }) {
                if progress.fraction > 0 {
                    enter("compile", String(localized: "Compile and link"))
                } else {
                    enter("plan", String(localized: "Plan the build"))
                }
            }
            send(.progress(progress))
            // The bar shows the rest; hundreds of counts would hide the warnings.
            if let target = progress.target, state.withLock({ $0.targets.insert(target).inserted }) {
                send(.log(String(localized: "Building \(target)")))
            }
        } else {
            send(.log(text))
        }
    }

    /// Ends the step that's running, and starts this one.
    func enter(_ id: String, _ title: String) {
        state.withLock { state in
            guard state.current?.id != id else { return }
            finish(&state, as: .done)
            let step = BuildStep(id: id, title: title, state: .running)
            state.current = step
            send(.step(step))
        }
    }

    func end(failed: Bool) {
        state.withLock { finish(&$0, as: failed ? .failed : .done) }
    }

    private func finish(_ state: inout State, as result: BuildStep.State) {
        guard var step = state.current else { return }
        step.state = result
        state.current = nil
        send(.step(step))
    }
}
#endif

#if canImport(XKit)
/// What SwiftBuild keeps for the next build of a project.
private struct DerivedData {
    let folder: URL
    /// Where the folder was in the last build
    private var place: URL { folder.appendingPathComponent("xtool-place.txt") }

    init(for project: URL) {
        folder = project.deletingLastPathComponent()
            .appendingPathComponent(BuildEngine.outputFolder, isDirectory: true)
            .appendingPathComponent(".xtool-tmp/DerivedData", isDirectory: true)
    }

    /// iOS may move the app's files when it updates the app. SwiftBuild goes by whole paths, so it
    /// would build everything again, and warn about each file at its old place.
    var canContinue: Bool { (try? String(contentsOf: place, encoding: .utf8)) == folder.path }

    func prepare() throws {
        guard !canContinue else { return }
        let files = FileManager.default
        // The packages of an Xcode project are in a folder that's named after the project's whole path.
        let packages = folder.deletingLastPathComponent().appendingPathComponent("packages", isDirectory: true)
        for old in [folder, packages] where files.fileExists(atPath: old.path) { try files.removeItem(at: old) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(folder.path.utf8).write(to: place)
    }
}
#endif

/// What the build library prints when a phase of the build starts or ends (`DeviceBuild` in Sources/XToolBuild).
struct BuildPhaseLine: Equatable {
    var id: String
    var state: BuildStep.State

    init?(_ output: String) {
        guard let match = output.wholeMatch(of: /\x{1B}\]xtool;([a-z]+);([a-z]+)\x{07}/) else { return nil }
        id = String(match.1)
        state = switch match.2 {
        case "started": .running
        case "failed": .failed
        default: .done
        }
    }

    var title: String {
        switch id {
        case "scripts": String(localized: "Run scripts")
        case "compile": String(localized: "Compile")
        case "resources": String(localized: "Assets and resources")
        case "link": String(localized: "Link")
        case "sign": String(localized: "Prepare signing")
        default: id.capitalized
        }
    }
}

/// The line that xtool rewrites in a terminal while it builds: "[12.50%] MyApp Compiling …".
struct BuildProgress: Equatable {
    var fraction: Double
    var message: String
    /// How many things have started, and how many there are to do as far as SwiftBuild knows now
    var started: Int?
    var known: Int?
    /// How much of the whole plan is done, from 0 to 1, with what was up to date
    var planned: Double?
    /// What's being built
    var target: String?

    init?(_ output: String) {
        guard let match = output.wholeMatch(of: /\x{1B}\[2K\r\[([0-9.]+)%\] (.*)/),
              let percent = Double(match.1)
        else { return nil }
        fraction = percent / 100
        // SwiftBuild puts thin spaces around the slash.
        message = String(match.2).replacing("\u{2009}", with: " ")
        // While it plans, it counts other things and always says 0%.
        guard percent > 0, let counts = message.wholeMatch(of: /(.+?)(?:-product)? (\d+) \/ (\d+)/),
              let started = Int(counts.2), let known = Int(counts.3), known > 0 else { return }
        self.started = started
        self.known = known
        if counts.1 != "Building" { target = String(counts.1) }
        // Its percentage is 20% the plan and 80% these counts, whose total grows during the build.
        planned = min(max((percent - 80 * Double(started) / Double(known)) / 20, 0), 1)
    }
}
