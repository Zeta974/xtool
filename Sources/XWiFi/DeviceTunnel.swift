import Foundation

/// An encrypted tunnel to a device that was paired from its own settings (iOS 27).
///
/// Such a device doesn't take a pair record at lockdown's usual port. Its services are only
/// inside the tunnel, each at a port of its own.
package protocol DeviceTunnel: Sendable {
    /// The device's services now. Opens the tunnel again if it was lost, e.g. because iOS
    /// closed the app's connections in the background.
    func services() async throws -> [String: DeviceTunnelService]

    /// Connects to a port inside the tunnel and returns a socket the caller closes.
    /// `checkIn` does the greeting that lockdown-style services want first.
    func connect(to port: Int, checkIn: Bool) async throws -> CInt
}

package struct DeviceTunnelService: Hashable, Sendable, Codable {
    package var port: Int
    /// Speaks XPC instead of a lockdown-style protocol.
    package var xpc: Bool

    package init(port: Int, xpc: Bool) {
        self.port = port
        self.xpc = xpc
    }
}

extension [String: DeviceTunnelService] {
    static let lockdown = "com.apple.mobile.lockdown.remote.trusted"

    /// The service lockdown knows as `name`. In a tunnel most of them have a suffix.
    func lockdownService(_ name: String) -> DeviceTunnelService? {
        [name + ".shim.remote", name].lazy.compactMap { self[$0] }.first { !$0.xpc }
    }
}

/// Lets libimobiledevice talk to the lockdown service inside a tunnel.
///
/// That one already trusts us, so it has no sessions, and it starts no services: those are
/// listed with the tunnel. This answers such requests itself, and passes the others on.
package struct TunnelLockdown {
    var services: [String: DeviceTunnelService]
    private var received = Data()

    init(services: [String: DeviceTunnelService]) {
        self.services = services
    }

    enum Action: Equatable {
        /// Send this to the device.
        case forward(Data)
        /// Send this back to the client.
        case reply(Data)
    }

    enum Error: Swift.Error, Equatable {
        case invalidLength(Int)
    }

    /// The pair record libimobiledevice reads before it asks for a session. Without TLS, it
    /// only uses the names in it.
    static func pairRecord(udid: String) -> [String: Any] {
        ["HostID": hostID, "SystemBUID": hostID, "UDID": udid]
    }

    /// Whether `record` is one of ours, so that the device it's for is behind a tunnel.
    package static func isPairRecord(_ record: Data) -> Bool {
        let object = try? PropertyListSerialization.propertyList(from: record, format: nil)
        return (object as? [String: Any])?["HostID"] as? String == hostID
    }

    private static let hostID = "00000000-0000-4000-8000-000000000000"

    /// What to do with the next bytes from the client.
    mutating func receive(_ bytes: some Collection<UInt8>) throws -> [Action] {
        received.append(contentsOf: bytes)
        var actions: [Action] = []
        while received.count >= 4 {
            let length = received.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= 16 << 20 else { throw Error.invalidLength(length) }
            guard received.count >= 4 + length else { break }
            let frame = Data(received.prefix(4 + length))
            received = Data(received.dropFirst(4 + length))
            if let answer = answer(to: Data(frame.dropFirst(4))) {
                actions.append(.reply(try Self.frame(answer)))
            } else {
                actions.append(.forward(frame))
            }
        }
        return actions
    }

    static func frame(_ message: [String: Any]) throws -> Data {
        let body = try PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    private func answer(to message: Data) -> [String: Any]? {
        let object = try? PropertyListSerialization.propertyList(from: message, format: nil)
        guard let message = object as? [String: Any], let request = message["Request"] as? String else { return nil }
        var answer: [String: Any] = ["Request": request, "Result": "Success"]
        switch request {
        case "StartSession":
            answer["SessionID"] = UUID().uuidString
            answer["EnableSessionSSL"] = false
        case "StopSession", "Goodbye", "ValidatePair":
            break
        case "StartService":
            let name = message["Service"] as? String ?? ""
            answer["Service"] = name
            if let service = services.lockdownService(name) {
                answer["Port"] = service.port
                answer["EnableServiceSSL"] = false
            } else {
                answer["Result"] = "Failure"
                answer["Error"] = "InvalidService"
            }
        default:
            return nil
        }
        return answer
    }
}
