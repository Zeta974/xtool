import Foundation
import Observation

/// The Metal compilers on this iPhone, for Settings › SDK. Builds get theirs themselves.
@MainActor
@Observable
final class MetalController {
    private(set) var installed: [MetalCompiler] = []
    /// The SDKs whose compiler is here
    private(set) var complete: Set<InstalledSDK.ID> = []
    private(set) var progress: MetalCompiler.Progress?
    private(set) var error: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func refresh(_ sdks: [InstalledSDK]) async {
        installed = await MetalCompiler.installed()
        complete = Set(sdks.filter { MetalCompiler.installed(for: $0) != nil }.map(\.id))
    }

    func download(for sdk: InstalledSDK, of sdks: [InstalledSDK]) {
        guard task == nil else { return }
        error = nil
        progress = .preparing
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
                }
            }
            progress = nil
            await refresh(sdks)
            task = nil
        }
    }

    func cancel() { task?.cancel() }

    func remove(_ compiler: MetalCompiler, of sdks: [InstalledSDK]) async {
        do {
            try compiler.remove()
        } catch {
            self.error = error.userMessage
        }
        await refresh(sdks)
    }
}
