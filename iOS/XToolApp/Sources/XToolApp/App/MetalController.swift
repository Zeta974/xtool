import Foundation
import Observation

/// The Metal compilers on this iPhone, for Settings › SDK. Builds get theirs themselves.
@MainActor
@Observable
final class MetalController {
    private(set) var installed: [MetalCompiler] = []
    /// The compiler of each SDK, if it's here. Some SDKs share one.
    private(set) var compilers: [InstalledSDK.ID: MetalCompiler] = [:]
    /// The SDK whose compiler is on its way
    private(set) var current: InstalledSDK.ID?
    private(set) var progress: MetalCompiler.Progress?
    private(set) var error: String?
    /// The SDK that `error` is about
    private(set) var failed: InstalledSDK.ID?
    @ObservationIgnored private var task: Task<Void, Never>?

    func refresh(_ sdks: [InstalledSDK]) async {
        installed = await MetalCompiler.installed()
        compilers = [:]
        for sdk in sdks { compilers[sdk.id] = MetalCompiler.installed(for: sdk) }
    }

    /// The ones that no SDK here uses any more
    var unused: [MetalCompiler] { installed.filter { !Set(compilers.values.map(\.id)).contains($0.id) } }

    func download(for sdk: InstalledSDK, of sdks: [InstalledSDK]) {
        guard task == nil else { return }
        error = nil
        progress = .preparing
        current = sdk.id
        task = Task {
            do {
                _ = try await MetalCompiler.install(for: sdk) { progress in
                    Task { @MainActor in
                        // The last ones can come after the end.
                        if let last = self.progress, last.fraction < progress.fraction { self.progress = progress }
                    }
                }
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    self.error = error.userMessage
                    failed = sdk.id
                }
            }
            progress = nil
            current = nil
            await refresh(sdks)
            task = nil
        }
    }

    func cancel() { task?.cancel() }

    /// Removes an SDK's compiler, unless another SDK uses it too.
    func removeCompiler(of sdk: InstalledSDK, of sdks: [InstalledSDK]) async {
        guard let compiler = compilers[sdk.id], isOnly(for: sdk) else { return }
        await remove(compiler, of: sdks)
    }

    /// Whether no other SDK uses this one's compiler.
    func isOnly(for sdk: InstalledSDK) -> Bool {
        !compilers.contains { $0.key != sdk.id && $0.value.id == compilers[sdk.id]?.id }
    }

    func remove(_ compiler: MetalCompiler, of sdks: [InstalledSDK]) async {
        do {
            try compiler.remove()
        } catch {
            self.error = error.userMessage
        }
        await refresh(sdks)
    }
}
