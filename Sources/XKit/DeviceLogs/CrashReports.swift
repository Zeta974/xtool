import Foundation
import SwiftyMobileDevice
import libimobiledevice

/// The device's crash reports (`com.apple.crashreportcopymobile`), as `idevicecrashreport` reads them.
public struct CrashReports: Sendable {
    public struct Log: Sendable, Hashable, Identifiable {
        public var path: String
        public var date: Date?

        public var id: String { path }

        public init(path: String, date: Date?) {
            self.path = path
            self.date = date
        }

        public var formattedDate: String {
            guard let date else { return "                   " }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter.string(from: date)
        }
    }

    private let afc: AFCClient

    /// Keeps the connection's heartbeat going, which iOS wants over Wi-Fi.
    private let connection: Connection

    public init(connection: Connection) async throws {
        let device = connection.device
        let lockdown = connection.client
        self.connection = connection
        // Ask the device to move new reports to where the copy service can see them.
        Self.runMover(device: device, lockdown: lockdown)
        let service = try LockdownClient.ServiceDescriptor(
            client: lockdown, serviceIdentifier: "com.apple.crashreportcopymobile"
        )
        afc = try AFCClient(device: device, service: service)
    }

    /// Newest first.
    public func list() throws -> [Log] {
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

    public func read(_ log: Log) throws -> Data {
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
