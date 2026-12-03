import Foundation
import ArgumentParser
import SwiftyMobileDevice
import libimobiledevice
import XUtils
import XCLIUtils
import XKit

struct LogsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "logs",
        abstract: "Stream a device's console logs",
        discussion: """
        Shows the device's log messages live, like the Console app or Xcode's console. \
        Messages an app logs with Logger/os_log/NSLog show up here; plain print() output \
        doesn't (iOS only shows that to a debugger). Press Ctrl-C to stop.

        Examples:
          xtool logs --process MyApp      # only MyApp's messages
          xtool logs --grep "error"       # only lines containing "error"
        """
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Option(name: .shortAndLong, help: "Only show messages from this process (e.g. your app's executable name).")
    var process: String?

    @Option(name: .shortAndLong, help: "Only show lines containing this text (case-insensitive).")
    var grep: String?

    func run() async throws {
        let client = try await connectionOptions.client()
        let relay = try SyslogRelay(device: client.device)
        d.out.print("Streaming logs from \(client.deviceName). Press Ctrl-C to stop.", stream: .stderr)

        let processMarkers = process.map { [" \($0)[", " \($0)("] } ?? []
        var pending: [UInt8] = []
        while !Task.isCancelled {
            guard let chunk = try relay.receive() else {
                await Task.yield()
                continue
            }
            pending += chunk
            // Lines end in "\n"; the relay separates messages with NUL bytes too.
            while let end = pending.firstIndex(where: { $0 == 0x0A || $0 == 0 }) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                pending.removeSubrange(...end)
                guard !line.isEmpty else { continue }
                if !processMarkers.isEmpty, !processMarkers.contains(where: line.contains) { continue }
                if let grep, !line.localizedCaseInsensitiveContains(grep) { continue }
                d.out.print(line)
            }
        }
    }
}

/// `com.apple.syslog_relay`: the device's log stream as text, as `idevicesyslog` reads it.
final class SyslogRelay {
    private let client: syslog_relay_client_t

    init(device: Device) throws {
        let lockdown = try LockdownClient(device: device, label: "xtool", performHandshake: true)
        let service = try LockdownClient.ServiceDescriptor(client: lockdown, serviceIdentifier: SYSLOG_RELAY_SERVICE_NAME)
        var client: syslog_relay_client_t?
        let result = syslog_relay_client_new(device.raw, service.raw, &client)
        guard result == SYSLOG_RELAY_E_SUCCESS, let client else {
            throw Console.Error("Couldn't start the device's log service (error \(result.rawValue)).")
        }
        self.client = client
    }

    deinit { syslog_relay_client_free(client) }

    /// The next bytes, or nil if none arrived within half a second.
    func receive() throws -> [UInt8]? {
        var buffer = [CChar](repeating: 0, count: 4096)
        var received: UInt32 = 0
        let result = syslog_relay_receive_with_timeout(client, &buffer, UInt32(buffer.count), &received, 500)
        switch result {
        case SYSLOG_RELAY_E_SUCCESS where received > 0:
            return buffer.prefix(Int(received)).map { UInt8(bitPattern: $0) }
        case SYSLOG_RELAY_E_SUCCESS, SYSLOG_RELAY_E_TIMEOUT:
            return nil
        default:
            throw Console.Error("The device closed the log stream (error \(result.rawValue)).")
        }
    }
}
