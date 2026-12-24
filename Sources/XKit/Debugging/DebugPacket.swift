import Foundation

/// The packets of GDB's remote protocol, which debugserver speaks: `$<content>#<checksum>`.
struct DebugPacketReader {
    private var received: [UInt8] = []

    /// The contents of the packets that are complete now.
    mutating func append(_ bytes: some Sequence<UInt8>) -> [[UInt8]] {
        received.append(contentsOf: bytes)
        var packets: [[UInt8]] = []
        while let start = received.firstIndex(of: UInt8(ascii: "$")),
              let end = received[start...].firstIndex(of: UInt8(ascii: "#")),
              end + 2 < received.count {
            packets.append(Self.decode(received[(start + 1)..<end]))
            received.removeFirst(end + 3)
        }
        return packets
    }

    /// Undoes the protocol's escapes and repetitions.
    static func decode(_ content: some Collection<UInt8>) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(content.count)
        var bytes = content.makeIterator()
        while let byte = bytes.next() {
            switch byte {
            case UInt8(ascii: "}"):
                if let next = bytes.next() { result.append(next ^ 0x20) }
            case UInt8(ascii: "*"):
                if let count = bytes.next(), count >= 29, let last = result.last {
                    result.append(contentsOf: repeatElement(last, count: Int(count) - 29))
                }
            default:
                result.append(byte)
            }
        }
        return result
    }

    static func encode(_ content: String) -> Data {
        var bytes: [UInt8] = []
        for byte in content.utf8 {
            if "$#}*".utf8.contains(byte) {
                bytes += [UInt8(ascii: "}"), byte ^ 0x20]
            } else {
                bytes.append(byte)
            }
        }
        let sum = bytes.reduce(0) { $0 &+ $1 }
        return Data([UInt8(ascii: "$")] + bytes + Array("#\(String(format: "%02x", sum))".utf8))
    }
}

/// Why a process stopped.
public struct DebugStop: Sendable, Hashable {
    public var signal: Int
    public var thread: UInt64?
    /// The kernel's exception, e.g. 1 for a bad access
    public var exception: Int?
    public var exceptionData: [UInt64] = []
    public var reason: String?
    /// What the system says about it
    public var description: String?

    /// Reads what debugserver sends when a process stops, e.g. `T05thread:1f03;metype:6;mecount:2;…`.
    init?(packet: String) {
        guard let kind = packet.first, "TS".contains(kind), let signal = Int(packet.dropFirst().prefix(2), radix: 16)
        else { return nil }
        self.signal = signal
        for field in packet.dropFirst(3).split(separator: ";") {
            let parts = field.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let value = parts[1]
            switch parts[0] {
            case "thread": thread = UInt64(value.split(separator: ".").last ?? value, radix: 16)
            case "metype": exception = Int(value, radix: 16)
            case "medata": exceptionData.append(UInt64(value, radix: 16) ?? 0)
            case "reason": reason = String(value)
            case "description": description = [UInt8](hex: value).map { String(decoding: $0, as: UTF8.self) }
            default: break
            }
        }
    }

    /// Whether the app was going to end here, rather than being paused.
    public var isCrash: Bool {
        if let exception { return (1...3).contains(exception) || exception == 6 && !isPause || exception >= 10 }
        return [4, 5, 6, 8, 10, 11].contains(signal) && !isPause
    }

    /// Paused by us, or at a breakpoint
    private var isPause: Bool { ["breakpoint", "trace", "signal"].contains(reason) && signal != 6 && signal != 11 }

    /// As Xcode writes it, e.g. "EXC_BAD_ACCESS (code=1, address=0x10)".
    public var title: String {
        let names = [
            1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 6: "EXC_BREAKPOINT",
            10: "EXC_CRASH", 11: "EXC_RESOURCE", 12: "EXC_GUARD",
        ]
        guard let exception, let name = names[exception] else { return "signal \(Self.name(ofSignal: signal))" }
        guard let code = exceptionData.first else { return name }
        let detail = exceptionData.dropFirst().first.map {
            ", \(exception == 1 ? "address" : "subcode")=0x\(String($0, radix: 16))"
        }
        return "\(name) (code=\(code)\(detail ?? ""))"
    }

    private static func name(ofSignal signal: Int) -> String {
        [2: "SIGINT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL", 10: "SIGBUS",
         11: "SIGSEGV", 13: "SIGPIPE", 15: "SIGTERM", 17: "SIGSTOP"][signal] ?? "\(signal)"
    }
}

extension [UInt8] {
    init?(hex: some StringProtocol) {
        let digits = Swift.Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = Self.value(ofDigit: digits[index]), let low = Self.value(ofDigit: digits[index + 1])
            else { return nil }
            bytes.append(high << 4 | low)
        }
        self = bytes
    }

    private static func value(ofDigit digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): digit - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    /// The little-endian numbers in here.
    var words: [UInt64] {
        stride(from: 0, to: count / 8 * 8, by: 8).map { start in
            (0..<8).reduce(0) { $0 | UInt64(self[start + $1]) << (8 * UInt64($1)) }
        }
    }
}
