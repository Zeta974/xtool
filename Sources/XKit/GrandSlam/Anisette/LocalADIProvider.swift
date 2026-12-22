#if os(macOS) || os(Linux) || os(Android)
import Foundation
import Crypto

/// Mac-style anisette made on this machine, with no anisette server: the `xtool-adi` helper
/// (Android/adi/xtool-adi.cpp) runs apple-auth's native implementation of Apple's Mac ADI.
/// xtool still does the provisioning HTTP exchange with Apple itself (ADIDataProvider).
///
/// Chosen with `XTL_ANISETTE=local` and remembered from then on; `XTL_ANISETTE=server` goes back
/// to anisette servers. Android starts with it. `XTL_ADI_HELPER` overrides the helper's path.
/// With `XTL_ANISETTE_URL` also set, the ADI work goes to that `xtool-adi serve` instead of a
/// helper process. Both make the same identity from the same adi.pb, so switching between them
/// keeps the login.
/// `XTL_ADI_PLATFORM=windows` (also read by the helper) presents an iCloud for Windows identity
/// instead of a Mac.
struct LocalADIProvider: RawADIProvider {
    struct HelperError: Error, CustomStringConvertible {
        var message: String
        var description: String { "Local anisette (xtool-adi) failed: \(message)" }
    }

    /// The Mac client info to send. Since December 2026 Apple's login answers HTTP 503 to every
    /// request whose client info says `<macOS;...>` (any version, any anisette), while the older
    /// `<Mac OS X;...>` form is still served.
    static let macClientInfo = "<iMac20,1> <Mac OS X;10.15.7;19H2026> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"

    static let windows = ProcessInfo.processInfo.environment["XTL_ADI_PLATFORM"] == "windows"

    private static let macProviderID = "mac-local"

    var providerID: String { Self.windows ? "windows-local" : Self.macProviderID }

    /// Whether to use local anisette. Without a choice in `environment`, keeps the provider of the
    /// last login: another one is a different device to Apple, so switching logs the user out, and
    /// the public servers' anisette can be refused at login (-29004, "environment mismatch").
    static func isSelected(
        environment: [String: String],
        lastProviderID: String?,
        hasHelper: Bool
    ) -> Bool {
        if let choice = environment["XTL_ANISETTE"], !choice.isEmpty { return choice == "local" }
        if environment["XTL_ANISETTE_URL"] != nil { return false }
        if let lastProviderID { return lastProviderID == macProviderID }
        #if os(Android)
        return hasHelper
        #else
        return false
        #endif
    }

    func localUserID(for uid: UUID) -> String? {
        // On macOS, X-Apple-I-MD-LU is the base64 of the device ID (X-Mme-Device-Id); Windows
        // uses xtool's default (an uppercase SHA-256 hex).
        Self.windows ? nil : Data(uid.uuidString.utf8).base64EncodedString()
    }

    func clientInfo() async throws -> ClientInfoWithUserAgent {
        // The identities apple-auth's Mac and Windows presets use, which its ADI was validated with.
        if Self.windows {
            ClientInfoWithUserAgent(
                clientInfo: "<PC> <Windows;6.2(0,0);9200> <com.apple.AuthKitWin/1 (com.apple.iCloud/1)>",
                akdUserAgent: "iCloud/7.4"
            )
        } else {
            ClientInfoWithUserAgent(clientInfo: Self.macClientInfo, akdUserAgent: "akd/1.0")
        }
    }

    /// An `xtool-adi serve` to use instead of running the helper (`XTL_ANISETTE_URL`).
    private static let server: OmnisetteADIProvider? = ProcessInfo.processInfo
        .environment["XTL_ANISETTE_URL"]
        .flatMap(URL.init(string:))
        .map { OmnisetteADIProvider(servers: [$0]) }

    func startProvisioning(spim: Data, userID: UUID) async throws -> (RawADIProvisioningSession, Data) {
        if let server = Self.server {
            return try await server.startProvisioning(spim: spim, userID: userID)
        }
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
        if let server = Self.server {
            // keep our routing info: the server doesn't know it and answers a placeholder
            var placeholder = routingInfo
            return try await server.requestOTP(
                userID: userID,
                routingInfo: &placeholder,
                provisioningInfo: provisioningInfo
            )
        }
        let helper = try HelperProcess(arguments: ["headers", Self.hardwareID(for: userID)])
        try helper.writeLine(provisioningInfo.base64EncodedString())
        let machineID = try helper.readData()
        let otp = try helper.readData()
        try helper.finish()
        return (machineID, otp)
    }

    /// The 20-byte hardware binding of adi.pb: fixed per identity, so the stored provisioning
    /// keeps working. `xtool-adi serve` derives the same from the identifier (the UUID's bytes).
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
        or set XTL_ANISETTE=server to use anisette servers.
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
