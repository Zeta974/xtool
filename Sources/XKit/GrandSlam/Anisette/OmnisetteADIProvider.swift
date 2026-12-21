#if canImport(Android)
import Android
#endif
import Foundation
import Dependencies

struct OmnisetteADIProvider: RawADIProvider {
    @Dependency(\.httpClient) private var client

    // should implement v3 of https://github.com/SideStore/omnisette-server, backed by macOS:
    // Apple refuses Android-identifying anisette for GSA (xtool #380), so the older Android-based
    // servers (ani.sidestore.io, ani.sidestore.app, ...) can't stand in. Same list as iloader's
    // (nab138/iloader src/pages/Settings.tsx, December 2026).
    static let defaultServers = [
        "https://mac-ani.jkcoxson.com",
        "https://ani.iloader.app",
        "https://new.ani.sidestore.io",
        "https://ani3.stikstore.app",
        "https://ani2.iloader.app",
    ].compactMap(URL.init(string:))

    /// The servers to try, in order. `XTL_ANISETTE_URL` replaces the list.
    private let servers: [URL]
    /// The server that answered last, tried first next time (servers go down).
    private static let preferred = LockIsolated<URL?>(nil)

    init(servers: [URL]? = nil) {
        if let servers {
            self.servers = servers
        } else if let custom = ProcessInfo.processInfo.environment["XTL_ANISETTE_URL"],
                  let url = URL(string: custom) {
            self.servers = [url]
        } else {
            self.servers = Self.defaultServers
        }
    }

    /// Runs `body` against each server until one answers. Omnisette v3 is stateless (the client
    /// keeps adi.pb), so any server can take over.
    private func withServer<T>(_ body: (URL) async throws -> T) async throws -> T {
        var order = servers
        if let preferred = Self.preferred.value, let index = order.firstIndex(of: preferred) {
            order.insert(order.remove(at: index), at: 0)
        }
        var lastError: (any Error)?
        for url in order {
            do {
                let result = try await body(url)
                Self.preferred.setValue(url)
                return result
            } catch let error as DecodingError {
                // The server answered, just not with what we asked for: another won't help.
                throw error
            } catch {
                if error is CancellationError { throw error }
                lastError = error
            }
        }
        throw lastError ?? CancellationError()
    }

    /// A server answered with something other than what was asked for (usually an error
    /// message); unlike a `DecodingError`, the next server is tried.
    struct ServerError: Error, CustomStringConvertible {
        var server: URL
        var response: Data

        var description: String {
            struct Message: Decodable {
                var result: String?
                var message: String?
            }
            let message = (try? OmnisetteADIProvider.decoder.decode(Message.self, from: response))
                .flatMap { $0.message ?? $0.result }
                ?? String(decoding: response.prefix(300), as: UTF8.self)
            return "Anisette server \(server.absoluteString) failed: \(message)"
        }
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dataDecodingStrategy = .base64
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dataEncodingStrategy = .base64
        return encoder
    }()

    func clientInfo() async throws -> ClientInfoWithUserAgent {
        struct ClientInfo: Decodable {
            let clientInfo: String
            let userAgent: String
        }
        let body = try await withServer { url in
            try await client.makeRequest(HTTPRequest(url: url.appendingPathComponent("v3/client_info"))).body
        }
        let clientInfo = try Self.decoder.decode(ClientInfo.self, from: body)
        #if os(macOS) || os(Linux) || os(Android)
        // Apple now answers 503 to `<macOS;...>` client info: send the form it still serves.
        let info = clientInfo.clientInfo.contains("<macOS;") ? LocalADIProvider.macClientInfo : clientInfo.clientInfo
        #else
        let info = clientInfo.clientInfo
        #endif
        return ClientInfoWithUserAgent(
            clientInfo: info,
            akdUserAgent: clientInfo.userAgent,
        )
    }

    func startProvisioning(spim: Data, userID: UUID) async throws -> (RawADIProvisioningSession, Data) {
        try await withServer { server in
            var url = server.appendingPathComponent("v3/provisioning_session")
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.scheme = components.scheme == "http" ? "ws" : "wss"
            url = components.url!

            let task = try await client.makeWebSocket(url: url)
            let connection = OmnisetteProvisioningSession(task: task)
            let cpim = try await connection.startProvisioning(spim: spim, userID: userID)
            return (connection, cpim)
        }
    }

    func requestOTP(
        userID: UUID,
        routingInfo: inout UInt64,
        provisioningInfo: Data
    ) async throws -> (machineID: Data, otp: Data) {
        struct Request: Encodable {
            let identifier: Data
            let adiPb: Data
        }

        struct Response: Decodable {
            var machineID: Data
            var otp: Data
            var rinfo: String

            private enum CodingKeys: String, CodingKey {
                case machineID = "X-Apple-I-MD-M"
                case otp = "X-Apple-I-MD"
                case rinfo = "X-Apple-I-MD-RINFO"
            }
        }

        let body = try Self.encoder.encode(Request(
            identifier: userID.rawBytes,
            adiPb: provisioningInfo
        ))
        let decoded = try await withServer { url in
            var request = HTTPRequest(url: url.appendingPathComponent("v3/get_headers"))
            request.method = .post
            request.headerFields[.contentType] = "application/json"
            let response = try await client.makeRequest(request, body: body).body
            // A server that can't make headers answers {"result": "GetHeadersError", "message": ...}
            // instead: let the next server try.
            do {
                return try Self.decoder.decode(Response.self, from: response)
            } catch {
                throw ServerError(server: url, response: response)
            }
        }
        if let rinfo = UInt64(decoded.rinfo) {
            routingInfo = rinfo
        }
        return (decoded.machineID, decoded.otp)
    }
}

private final class OmnisetteProvisioningSession: RawADIProvisioningSession {
    let task: WebSocketSession

    init(task: WebSocketSession) {
        self.task = task
    }

    deinit {
        close()
    }

    private func close() {
        task.close()
    }

    func startProvisioning(
        spim: Data,
        userID: UUID
    ) async throws -> Data {
        do {
            struct Response: Encodable {
                let identifier: Data
            }
            try await receive("GiveIdentifier")
            try await send(Response(identifier: userID.rawBytes))
        }

        do {
            struct Response: Encodable {
                let spim: Data
            }
            try await receive("GiveStartProvisioningData")
            try await send(Response(spim: spim))
        }

        do {
            struct Request: Decodable {
                let cpim: Data
            }
            return try await receive("GiveEndProvisioningData", as: Request.self).cpim
        }
    }

    func endProvisioning(routingInfo: UInt64, ptm: Data, tk: Data) async throws -> Data {
        defer { close() }
        do {
            struct Response: Encodable {
                let ptm: Data
                let tk: Data
            }
            try await send(Response(ptm: ptm, tk: tk))
        }

        do {
            struct Request: Decodable {
                let adiPb: Data
            }
            return try await receive("ProvisioningSuccess", as: Request.self).adiPb
        }
    }

    private struct Header: Decodable {
        let result: String
    }

    @discardableResult
    private func receive<T: Decodable>(_ message: String, as type: T.Type = EmptyResponse.self) async throws -> T {
        let data = switch try await task.receive() {
        case .data(let data): data
        case .text(let text): Data(text.utf8)
        @unknown default: Data()
        }
        let header = try OmnisetteADIProvider.decoder.decode(Header.self, from: data)
        guard header.result == message else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [],
                debugDescription: "Expected message '\(message)', got \(header.result)"
            ))
        }
        return try OmnisetteADIProvider.decoder.decode(type, from: data)
    }

    private func send<T: Encodable>(_ message: T) async throws {
        let encoded = try OmnisetteADIProvider.encoder.encode(message)
        try await task.send(.text(String(decoding: encoded, as: UTF8.self)))
    }
}

extension UUID {
    fileprivate var rawBytes: Data {
        withUnsafeBytes(of: uuid) { Data($0) }
    }
}
