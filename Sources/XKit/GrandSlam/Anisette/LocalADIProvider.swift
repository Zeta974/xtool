#if os(macOS) || os(Linux) || os(Android)
import Foundation
import Crypto

/// Mac-style anisette made on this machine, with no anisette server: the `xtool-adi` helper
/// (Android/adi/xtool-adi.cpp) runs apple-auth's native implementation of Apple's Mac ADI.
/// xtool still does the provisioning HTTP exchange with Apple itself (ADIDataProvider).
///
/// Opt in with `XTL_ANISETTE=local`. `XTL_ADI_HELPER` overrides the helper's path.
struct LocalADIProvider: RawADIProvider {
    struct HelperError: Error, CustomStringConvertible {
        var message: String
        var description: String { "Local anisette (xtool-adi) failed: \(message)" }
    }

    // Same Mac identity as apple-auth's Mac preset, which its ADI was validated with.
    static let clientInfo = "<MacBookPro18,3> <macOS;13.1;22C65> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let akdUserAgent = "akd/1.0"

    var providerID: String { "mac-local" }

    func localUserID(for uid: UUID) -> String? {
        // On macOS, X-Apple-I-MD-LU is the base64 of the device ID (X-Mme-Device-Id).
        Data(uid.uuidString.utf8).base64EncodedString()
    }

    func clientInfo() async throws -> ClientInfoWithUserAgent {
        ClientInfoWithUserAgent(clientInfo: Self.clientInfo, akdUserAgent: Self.akdUserAgent)
    }

    func startProvisioning(spim: Data, userID: UUID) async throws -> (RawADIProvisioningSession, Data) {
        let helper = try HelperProcess(arguments: ["provision", Self.hardwareID(for: userID)])
        try helper.writeLine(spim.base64EncodedString())
        let cpim = try helper.readData()
        return (LocalADIProvisioningSession(helper: helper), cpim)
    }

    func requestOTP(
        userID: UUID,
        routingInfo: inout UInt64,
        provisioningInfo: Data
    ) async throws -> (machineID: Data, otp: Data) {
        let helper = try HelperProcess(arguments: ["headers", Self.hardwareID(for: userID)])
        try helper.writeLine(provisioningInfo.base64EncodedString())
        let machineID = try helper.readData()
        let otp = try helper.readData()
        try helper.finish()
        return (machineID, otp)
    }

    /// The 20-byte hardware binding of adi.pb: fixed per identity, so the stored provisioning
    /// keeps working.
    private static func hardwareID(for userID: UUID) -> String {
        Insecure.SHA1.hash(data: Data(userID.uuidString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func helperURL() throws -> URL {
        let fileManager = FileManager.default
        if let custom = ProcessInfo.processInfo.environment["XTL_ADI_HELPER"] {
            return URL(fileURLWithPath: custom)
        }
        var candidates: [URL] = []
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let dir = executable.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent("xtool-adi"))
            // Termux: the binary is in $PREFIX/libexec/xtool, helpers in $PREFIX/bin
            candidates.append(dir.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("bin/xtool-adi"))
        }
        for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("xtool-adi"))
        }
        if let found = candidates.first(where: { fileManager.isExecutableFile(atPath: $0.path) }) {
            return found
        }
        throw HelperError(message: """
        the xtool-adi helper was not found. Update xtool (xtool-update), \
        or unset XTL_ANISETTE to use anisette servers.
        """)
    }
}

private final class LocalADIProvisioningSession: RawADIProvisioningSession, @unchecked Sendable {
    let helper: LocalADIProvider.HelperProcess

    init(helper: LocalADIProvider.HelperProcess) {
        self.helper = helper
    }

    deinit {
        helper.terminate()
    }

    func endProvisioning(routingInfo: UInt64, ptm: Data, tk: Data) async throws -> Data {
        try helper.writeLine("\(ptm.base64EncodedString()) \(tk.base64EncodedString())")
        let adiPb = try helper.readData()
        try helper.finish()
        return adiPb
    }
}

extension LocalADIProvider {
    /// One run of xtool-adi, spoken to a line at a time. The helper answers in milliseconds,
    /// so reads block.
    final class HelperProcess: @unchecked Sendable {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let errors = Pipe()
        private var buffer = Data()

        init(arguments: [String]) throws {
            process.executableURL = try LocalADIProvider.helperURL()
            process.arguments = arguments
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            try process.run()
        }

        func writeLine(_ line: String) throws {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        }

        func readData() throws -> Data {
            let line = try readLine()
            guard let data = Data(base64Encoded: line) else {
                throw HelperError(message: "unexpected output: \(line.prefix(200))")
            }
            return data
        }

        private func readLine() throws -> String {
            while true {
                if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer.removeSubrange(...newline)
                    return line
                }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { throw failure() }
                buffer.append(chunk)
            }
        }

        /// Waits for a clean exit.
        func finish() throws {
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            if process.terminationStatus != 0 { throw failure() }
        }

        func terminate() {
            if process.isRunning { process.terminate() }
        }

        private func failure() -> HelperError {
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return HelperError(message: stderr.isEmpty ? "exit status \(process.terminationStatus)" : stderr)
        }
    }
}
#endif
