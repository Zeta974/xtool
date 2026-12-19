import Foundation

#if os(macOS) || os(Linux) || os(Android)
/// Runs an external tool that reads its input on stdin and writes its output to
/// stdout (`rsvg-convert`, `pdftocairo`), as the rasterizers need.
enum FilterProcess {
    /// Runs `tool` (resolved from PATH when `executablePath` is /usr/bin/env)
    /// with `arguments`, streaming `input` to it; returns its stdout.
    static func run(
        executablePath: String,
        tool: String,
        arguments: [String],
        input: Data,
        installHint: String
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        // When executablePath is /usr/bin/env, prepend the tool name so env
        // resolves it from PATH; otherwise the caller gave the full path.
        let viaEnv = (executablePath as NSString).lastPathComponent == "env"
        process.arguments = (viaEnv ? [tool] : []) + arguments

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ToolError("Could not launch \(tool) via \(executablePath); \(installHint). Underlying error: \(error)")
        }

        // Stream the input into stdin on a background queue so we can drain
        // stdout concurrently. Sequential write-then-read deadlocks once the
        // input exceeds the OS pipe buffer (~64 KiB on Linux, smaller on
        // macOS): the tool blocks writing into a full stdout pipe nobody is
        // reading, while we block writing into a full stdin pipe.
        let stdinHandle = stdinPipe.fileHandleForWriting
        let writeErrorBox = ErrorBox()
        let writeSemaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            defer { writeSemaphore.signal() }
            do {
                try stdinHandle.write(contentsOf: input)
                try stdinHandle.close()
            } catch {
                writeErrorBox.set(error)
                try? stdinHandle.close()
            }
        }

        let stdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        writeSemaphore.wait()
        process.waitUntilExit()

        if let writeError = writeErrorBox.get() {
            throw ToolError("Failed to stream input to \(tool): \(writeError)")
        }
        guard process.terminationStatus == 0 else {
            throw ToolError("\(tool) exited \(process.terminationStatus): \(String(decoding: stderr, as: UTF8.self))")
        }
        return stdout
    }

    /// Thrown by `run`. The compiler wraps any rasterizer error into
    /// `XCAssetCompilerError.svgRasterizationFailed` / `pdfRasterizationFailed`.
    struct ToolError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    /// Lock-protected box for passing an Error across the stdin-writer
    /// thread boundary without tripping Swift 6's sendability checks.
    private final class ErrorBox: @unchecked Sendable {
        private let lock = NSLock()
        private var error: Error?
        func set(_ error: Error) { lock.lock(); defer { lock.unlock() }; self.error = error }
        func get() -> Error? { lock.lock(); defer { lock.unlock() }; return error }
    }
}
#endif
