import Foundation

/// Controls a process on a device through its debugserver.
public actor ProcessDebugger {
    public enum Event: Sendable {
        case stopped(DebugStop)
        /// The process ended by itself or by a signal.
        case exited(code: Int)
        case output(String)
        /// The connection ended, e.g. because the device left the network.
        case lost
    }

    public enum Error: LocalizedError {
        case refused(command: String, answer: String)
        case notAttached(String)
        case isRunning
        case lost

        public var errorDescription: String? {
            switch self {
            case .refused(let command, let answer): "The debugger refused \(command): \(answer)"
            case .notAttached(let reason): "The debugger couldn't attach to the app: \(reason)"
            case .isRunning: "Pause the app first."
            case .lost: "The connection to the debugger was lost."
            }
        }
    }

    public nonisolated let events: AsyncStream<Event>
    public private(set) var isRunning = false

    private let socket: DeviceSocket
    private let continuation: AsyncStream<Event>.Continuation
    private var reader = DebugPacketReader()
    private var acknowledges = true
    private var reply: CheckedContinuation<String, any Swift.Error>?
    /// Commands wait for the one before.
    private var turn: Task<Void, Never>?
    private var isLost = false
    /// The thread that stopped
    private var thread: UInt64?
    private var breakpoints: Set<UInt64> = []

    /// The signals that LLDB passes on without stopping the process, with the numbers of Apple's systems.
    private static let passed: Set<Int> = [14, 16, 20, 23, 27, 28]

    public init(socket: DeviceSocket) {
        self.socket = socket
        (events, continuation) = AsyncStream.makeStream()
        Task { await read() }
    }

    // MARK: - Control

    /// Attaches to a process, which stops it.
    public func attach(to pid: UInt32) async throws {
        try? socket.write(Data("+".utf8))
        if try await send("QStartNoAckMode") == "OK" { acknowledges = false }
        // debugserver then names the exception and the thread's details in its answers.
        _ = try? await send("QListThreadsInStopReply")
        _ = try? await send("QSetDetachOnError:1")
        let answer = try await send("vAttach;\(String(pid, radix: 16))")
        guard let stop = DebugStop(packet: answer) else {
            throw Error.notAttached(Self.message(of: answer))
        }
        thread = stop.thread
    }

    public func resume() async throws {
        guard !isRunning else { return }
        try await stepPastBreakpoint()
        guard !isLost else { throw Error.lost }
        isRunning = true
        try socket.write(DebugPacketReader.encode("c"))
    }

    /// Pauses the process whenever it gets to an address.
    public func addBreakpoint(at address: UInt64) async throws {
        try await setBreakpoint(at: address, true)
        breakpoints.insert(address)
    }

    public func removeBreakpoints() async throws {
        for address in breakpoints { try await setBreakpoint(at: address, false) }
        breakpoints = []
    }

    /// Whether a thread is at one of the breakpoints. debugserver only says that it stopped.
    public func isAtBreakpoint(_ thread: UInt64) async throws -> Bool {
        guard !breakpoints.isEmpty else { return false }
        return breakpoints.contains(Self.address(try await register(Self.registers.pc, of: thread)))
    }

    private func setBreakpoint(at address: UInt64, _ isSet: Bool) async throws {
        let answer = try await send("\(isSet ? "Z" : "z")0,\(String(address, radix: 16)),\(Self.instructionSize)")
        guard answer == "OK" else { throw Error.refused(command: "breakpoint", answer: Self.message(of: answer)) }
    }

    /// Runs the instruction that a breakpoint is on. The process would stop there again otherwise.
    private func stepPastBreakpoint() async throws {
        guard !breakpoints.isEmpty, let thread,
              case let address = Self.address(try await register(Self.registers.pc, of: thread)), breakpoints.contains(address)
        else { return }
        try await setBreakpoint(at: address, false)
        _ = try await send("vCont;s:\(String(thread, radix: 16))")
        try await setBreakpoint(at: address, true)
    }

    /// Stops the process. ``events`` tells when it has.
    public func pause() throws {
        guard isRunning else { return }
        try socket.write(Data([3]))
    }

    /// Ends the process.
    public func kill() async throws {
        if isRunning {
            try pause()
            for _ in 0..<40 where isRunning { try await Task.sleep(for: .milliseconds(50)) }
        }
        _ = try await send("k")
        socket.close()
    }

    /// Lets the process go on without a debugger.
    public func detach() async throws {
        if isRunning {
            try pause()
            for _ in 0..<40 where isRunning { try await Task.sleep(for: .milliseconds(50)) }
        }
        _ = try await send("D")
        socket.close()
    }

    /// Sends a command to the stopped process's debugserver.
    public func send(_ command: String) async throws -> String {
        let previous = turn
        let (done, finish) = AsyncStream.makeStream(of: Void.self)
        turn = Task { for await _ in done {} }
        defer { finish.finish() }
        await previous?.value
        guard !isRunning else { throw Error.isRunning }
        guard !isLost else { throw Error.lost }
        return try await withCheckedThrowingContinuation { continuation in
            reply = continuation
            do {
                try socket.write(DebugPacketReader.encode(command))
            } catch {
                reply = nil
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: - Looking at the process

    public func readMemory(at address: UInt64, count: Int) async throws -> [UInt8] {
        let answer = try await send("m\(String(address, radix: 16)),\(String(count, radix: 16))")
        guard !answer.isEmpty, !Self.isError(answer), let bytes = [UInt8](hex: answer) else {
            throw Error.refused(command: "memory read", answer: Self.message(of: answer))
        }
        return bytes
    }

    public func register(_ number: Int, of thread: UInt64) async throws -> UInt64 {
        // The thread that the next command is about
        _ = try await send("Hg\(String(thread, radix: 16))")
        let answer = try await send("p\(String(number, radix: 16))")
        guard !Self.isError(answer), let value = [UInt8](hex: answer)?.words.first else {
            throw Error.refused(command: "register read", answer: Self.message(of: answer))
        }
        return value
    }

    /// The functions that a thread is in, innermost first.
    public func callStack(of thread: UInt64, limit: Int = 60) async throws -> [UInt64] {
        let registers = Self.registers
        var addresses = [Self.address(try await register(registers.pc, of: thread))]
        var frame = Self.address(try await register(registers.fp, of: thread))
        // Each frame starts with the address of the one before, then where that goes on.
        while addresses.count < limit, frame != 0, frame.isMultiple(of: 8) {
            guard let saved = try? await readMemory(at: frame, count: 16).words, saved.count == 2 else { break }
            let next = Self.address(saved[0]), back = Self.address(saved[1])
            guard back != 0 else { break }
            addresses.append(back)
            guard next > frame else { break }
            frame = next
        }
        return addresses
    }

    /// The program and the libraries it loaded.
    public func images() async throws -> [LoadedImage] {
        struct Answer: Decodable { var images: [LoadedImage] }
        let answer = try await send(#"jGetLoadedDynamicLibrariesInfos:{"fetch_all_solibs":true}"#)
        guard !answer.isEmpty, !Self.isError(answer) else {
            throw Error.refused(command: "image list", answer: Self.message(of: answer))
        }
        return try JSONDecoder().decode(Answer.self, from: Data(answer.utf8)).images
    }

    #if arch(x86_64)
    private static let registers = (pc: 16, fp: 6)
    private static let instructionSize = 1
    #else
    private static let registers = (pc: 32, fp: 29)
    private static let instructionSize = 4
    #endif

    /// Without the signature that arm64e code puts in an address's upper bits
    private static func address(_ value: UInt64) -> UInt64 {
        #if arch(x86_64)
        value
        #else
        value & ((1 << 39) - 1)
        #endif
    }

    // MARK: - Answers

    private static func isError(_ answer: String) -> Bool {
        answer.first == "E" && answer.dropFirst().prefix(2).allSatisfy(\.isHexDigit)
    }

    private static func message(of answer: String) -> String {
        if answer.isEmpty { return "it doesn't know this" }
        let parts = answer.split(separator: ";", maxSplits: 1)
        if isError(answer), parts.count == 2, let text = [UInt8](hex: parts[1]) {
            return String(decoding: text, as: UTF8.self)
        }
        return answer
    }

    private func read() async {
        for await chunk in socket.chunks {
            for packet in reader.append(chunk) { handle(String(decoding: packet, as: UTF8.self)) }
        }
        isLost = true
        isRunning = false
        reply?.resume(throwing: Error.lost)
        reply = nil
        continuation.yield(.lost)
        continuation.finish()
    }

    private func handle(_ packet: String) {
        if acknowledges { try? socket.write(Data("+".utf8)) }
        guard isRunning else {
            reply?.resume(returning: packet)
            reply = nil
            return
        }
        switch packet.first {
        case "O":
            guard let text = [UInt8](hex: packet.dropFirst()) else { return }
            continuation.yield(.output(String(decoding: text, as: UTF8.self)))
        case "W", "X":
            isRunning = false
            continuation.yield(.exited(code: Int(packet.dropFirst().prefix(2), radix: 16) ?? 0))
        default:
            guard let stop = DebugStop(packet: packet) else { return }
            if stop.exception == nil || stop.exception == 5, Self.passed.contains(stop.signal) {
                try? socket.write(DebugPacketReader.encode("C\(String(format: "%02x", stop.signal))"))
                return
            }
            isRunning = false
            thread = stop.thread
            continuation.yield(.stopped(stop))
        }
    }
}

/// A program or library in memory.
public struct LoadedImage: Decodable, Sendable, Hashable {
    public struct Segment: Decodable, Sendable, Hashable {
        public var name: String
        public var vmaddr: UInt64
        public var vmsize: UInt64
    }

    public var path: String
    /// Where its header is
    public var address: UInt64
    public var segments: [Segment]?

    private enum CodingKeys: String, CodingKey {
        case path = "pathname"
        case address = "load_address"
        case segments
    }

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// The size of its code
    var size: UInt64 { segments?.first { $0.name == "__TEXT" }?.vmsize ?? 0 }
}

extension [LoadedImage] {
    /// The image that has an address in its code.
    public func image(at address: UInt64) -> LoadedImage? {
        self.first { image in
            address >= image.address && address - image.address < image.size
        }
    }
}
