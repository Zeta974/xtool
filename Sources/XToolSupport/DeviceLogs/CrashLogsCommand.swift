import Foundation
import ArgumentParser
import XUtils
import XCLIUtils
import XKit

struct CrashLogsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "crashlogs",
        abstract: "List or download crash logs from a device",
        discussion: """
        Like Xcode's "View Device Logs". With no options, lists the newest crash logs. \
        Pass part of a name (e.g. your app's executable) to only show its logs.

        Examples:
          xtool crashlogs MyApp           # list MyApp's crash logs
          xtool crashlogs MyApp --last    # print the newest one
          xtool crashlogs -o logs         # download all of them to ./logs
        """
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Argument(help: "Only logs whose file name contains this text (case-insensitive), e.g. the app's name.")
    var filter: String?

    @Flag(help: "Print the newest matching log.")
    var last = false

    @Option(name: .shortAndLong, help: "Download the matching logs to this directory.")
    var output: String?

    @Option(help: "How many logs to list.")
    var limit = 20

    func run() async throws {
        let client = try await connectionOptions.client()
        let reports = try await CrashReports(connection: client.connect())

        var logs = try reports.list()
        if let filter {
            logs = logs.filter { $0.path.localizedCaseInsensitiveContains(filter) }
        }
        guard !logs.isEmpty else {
            d.out.print(filter.map { "No crash logs matching '\($0)'." } ?? "No crash logs on the device.")
            return
        }

        if last {
            let data = try reports.read(logs[0])
            d.out.print("==> \(logs[0].path) (\(logs[0].formattedDate))", stream: .stderr)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        if let output {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for log in logs {
                let destination = directory.appendingPathComponent(log.path.replacingOccurrences(of: "/", with: "_"))
                if FileManager.default.fileExists(atPath: destination.path) { continue }
                try reports.read(log).write(to: destination)
                d.out.print(destination.path)
            }
            return
        }

        for log in logs.prefix(limit) {
            d.out.print("\(log.formattedDate)  \(log.path)")
        }
        if logs.count > limit {
            d.out.print("... and \(logs.count - limit) older. Pass --limit or -o to see them.")
        }
    }
}
