import Foundation
import ArgumentParser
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
        let relay = try await SyslogRelay(connection: client.connect())
        d.out.print("Streaming logs from \(client.deviceName). Press Ctrl-C to stop.", stream: .stderr)

        let processMarkers = process.map { [" \($0)[", " \($0)("] } ?? []
        for try await line in relay.lines() {
            if !processMarkers.isEmpty, !processMarkers.contains(where: line.contains) { continue }
            if let grep, !line.localizedCaseInsensitiveContains(grep) { continue }
            d.out.print(line)
        }
    }
}
