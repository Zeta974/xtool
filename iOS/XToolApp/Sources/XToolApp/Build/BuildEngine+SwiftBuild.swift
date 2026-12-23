import Foundation
#if canImport(XKit)
import XKit

extension BuildEngine {
    /// Gets the project from GitHub and builds it with ``BuildLibrary``.
    static let swiftBuild = BuildEngine(
        isAvailable: { BuildLibrary.isIncluded },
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
        let certificates = await AccountController.savedCertificates()
        let app = try await step("build", String(localized: "Build \(file)"), send) {
            let root = url.deletingLastPathComponent()
            let product = try await BuildLibrary().build(.init(
                project: url.path,
                root: root.path,
                scheme: project.scheme,
                configuration: request.configuration.rawValue.lowercased(),
                output: root.appendingPathComponent("xtool", isDirectory: true).path
            ), sign: { library in
                // Only projects with Swift packages come here.
                try RunningAppSigner(certificates: certificates).sign(library: library)
            }, log: { data in
                let text = String(decoding: data, as: UTF8.self)
                if let progress = BuildProgress(text) {
                    send(.progress(progress.fraction, progress.message))
                    send(.log("\(progress.message)\n"))
                } else {
                    send(.log(text))
                }
            })
            return (URL(fileURLWithPath: product.app, isDirectory: true), nil)
        }
        send(.built(app))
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
#endif

/// The line that xtool rewrites in a terminal while it builds: "[12.50%] MyApp Compiling …".
struct BuildProgress: Equatable {
    var fraction: Double
    var message: String

    init?(_ output: String) {
        guard let match = output.wholeMatch(of: /\x{1B}\[2K\r\[([0-9.]+)%\] (.*)/),
              let percent = Double(match.1)
        else { return nil }
        fraction = percent / 100
        message = String(match.2)
    }
}
