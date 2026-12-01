import Foundation
import ArgumentParser
import SwiftyMobileDevice
import libimobiledevice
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
        let reports = try CrashReports(device: client.device)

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

/// The device's crash reports (`com.apple.crashreportcopymobile`), as `idevicecrashreport` reads them.
struct CrashReports {
    struct Log {
        var path: String
        var date: Date?

        var formattedDate: String {
            guard let date else { return "                   " }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter.string(from: date)
        }
    }

    private let afc: AFCClient

    init(device: Device) throws {
        let lockdown = try LockdownClient(device: device, label: "xtool", performHandshake: true)
        // Ask the device to move new reports to where the copy service can see them.
        Self.runMover(device: device, lockdown: lockdown)
        let service = try LockdownClient.ServiceDescriptor(
            client: lockdown, serviceIdentifier: "com.apple.crashreportcopymobile"
        )
        afc = try AFCClient(device: device, service: service)
    }

    /// Newest first.
    func list() throws -> [Log] {
        var logs: [Log] = []
        func walk(_ directory: String, depth: Int) throws {
            for name in try afc.contentsOfDirectory(at: URL(fileURLWithPath: directory)) where name != "." && name != ".." {
                let path = directory == "/" ? "/\(name)" : "\(directory)/\(name)"
                let info = try afc.fileInfo(for: URL(fileURLWithPath: path))
                if info["st_ifmt"] == "S_IFDIR" {
                    if depth < 2 { try walk(path, depth: depth + 1) }
                } else if [".ips", ".crash", ".panic"].contains(where: { name.hasSuffix($0) }) {
                    let date = info["st_mtime"].flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1e9) }
                    logs.append(Log(path: String(path.dropFirst()), date: date))
                }
            }
        }
        try walk("/", depth: 0)
        return logs.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func read(_ log: Log) throws -> Data {
        let file = try afc.open(URL(fileURLWithPath: "/" + log.path), mode: .readOnly)
        var data = Data()
        while true {
            let chunk = try file.read(maxLength: 1 << 16)
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        return data
    }

    /// Starts `com.apple.crashreportmover` and waits for its "ping", which means it's done.
    /// Best effort: the copy service still shows what was already moved if this fails.
    private static func runMover(device: Device, lockdown: LockdownClient) {
        guard let service = try? LockdownClient.ServiceDescriptor(
            client: lockdown, serviceIdentifier: "com.apple.crashreportmover"
        ) else { return }
        var connection: idevice_connection_t?
        guard idevice_connect(device.raw, service.port, &connection) == IDEVICE_E_SUCCESS,
              let connection
        else { return }
        defer { idevice_disconnect(connection) }
        if service.isSSLEnabled, idevice_connection_enable_ssl(connection) != IDEVICE_E_SUCCESS {
            return
        }
        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !received.ends(with: Array("ping".utf8)) {
            var count: UInt32 = 0
            let result = buffer.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: 4) {
                    idevice_connection_receive_timeout(connection, $0, 4, &count, 1000)
                }
            }
            if count > 0 { received += buffer.prefix(Int(count)) }
            if result != IDEVICE_E_SUCCESS && result != IDEVICE_E_TIMEOUT { break }
        }
    }
}

extension Array where Element: Equatable {
    fileprivate func ends(with suffix: [Element]) -> Bool {
        count >= suffix.count && Array(self[(count - suffix.count)...]) == suffix
    }
}
