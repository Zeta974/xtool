import Foundation
import Crypto
import ConcurrencyExtras
import Dependencies

public protocol RawADIProvider: Sendable {
    func clientInfo() async throws -> ClientInfoWithUserAgent

    func startProvisioning(
        spim: Data,
        userID: UUID
    ) async throws -> (RawADIProvisioningSession, Data)

    func requestOTP(
        userID: UUID,
        routingInfo: inout UInt64,
        provisioningInfo: Data
    ) async throws -> (machineID: Data, otp: Data)

    /// Stored with the provisioning: a change makes xtool provision again (and log in again).
    var providerID: String { get }

    /// The X-Apple-I-MD-LU header for this identity, or nil for xtool's default.
    func localUserID(for uid: UUID) -> String?
}

extension RawADIProvider {
    public var providerID: String { "mac-omnisette" }
    public func localUserID(for uid: UUID) -> String? { nil }
}

public struct ClientInfoWithUserAgent: Sendable {
    public let clientInfo: String
    public let akdUserAgent: String
}

/// The provider refused the stored provisioning: provisioning again may help.
protocol StaleProvisioningError: Error {}

private struct UnimplementedRawADIProvider: RawADIProvider {
    func startProvisioning(
        spim: Data,
        userID: UUID
    ) async throws -> (any RawADIProvisioningSession, Data) {
        let closure: (Data, UUID) async throws -> (any RawADIProvisioningSession, Data) = unimplemented()
        return try await closure(spim, userID)
    }

    func requestOTP(
        userID: UUID,
        routingInfo: inout UInt64,
        provisioningInfo: Data
    ) async throws -> (machineID: Data, otp: Data) {
        let closure: (UUID, inout UInt64, Data) async throws -> (Data, Data) = unimplemented()
        return try await closure(userID, &routingInfo, provisioningInfo)
    }

    func clientInfo() async throws -> ClientInfoWithUserAgent {
        let closure: () async throws -> ClientInfoWithUserAgent = unimplemented()
        return try await closure()
    }
}

private enum RawADIProviderDependencyKey: DependencyKey {
    static let testValue: RawADIProvider = UnimplementedRawADIProvider()
    static let liveValue: RawADIProvider = {
        #if os(macOS) || os(Linux) || os(Android)
        @Dependency(\.keyValueStorage) var storage
        let environment = ProcessInfo.processInfo.environment
        let lastProviderID = (try? storage.string(forKey: ADIDataProvider.providerIDKey)) ?? nil
        if LocalADIProvider.isSelected(
            environment: environment,
            lastProviderID: lastProviderID,
            hasHelper: (try? LocalADIProvider.helperURL()) != nil
        ) {
            return LocalADIProvider(environment: environment, lastProviderID: lastProviderID)
        }
        #endif
        return OmnisetteADIProvider()
    }()
}

extension DependencyValues {
    public var rawADIProvider: RawADIProvider {
        get { self[RawADIProviderDependencyKey.self] }
        set { self[RawADIProviderDependencyKey.self] = newValue }
    }
}

public protocol RawADIProvisioningSession: Sendable {
    func endProvisioning(
        routingInfo: UInt64,
        ptm: Data,
        tk: Data
    ) async throws -> Data
}

// uses CoreADI APIs
public struct ADIDataProvider: AnisetteDataProvider {

    public enum ADIError: Error {
        case hashingFailed
        case noResponse
        case badStartResponse
        case badEndResponse
    }

    @Dependency(\.keyValueStorage) var storage
    @Dependency(\.rawADIProvider) var rawProvider
    @Dependency(\.httpClient) var httpClient

    private let lookupManager = GrandSlamLookupManager()
    private let _localUserUID: LockIsolated<UUID>

    private let _clientInfo = LockIsolated<ClientInfoWithUserAgent?>(nil)

    public init() {
        @Dependency(\.keyValueStorage) var storage
        @Dependency(\.rawADIProvider) var rawProvider

        let stored = (try? storage.string(forKey: Self.localUserUIDKey)).flatMap(UUID.init(uuidString:))
        self._localUserUID = LockIsolated(stored ?? UUID())
        if (try? storage.string(forKey: Self.providerIDKey)) != rawProvider.providerID {
            self.startNewDevice()
            try? storage.setString(rawProvider.providerID, forKey: Self.providerIDKey)
        } else if stored == nil {
            try? storage.setString(localUserUID.uuidString, forKey: Self.localUserUIDKey)
        }
    }

    private var localUserUID: UUID { _localUserUID.value }

    /// SHA256(local user UID), unless the provider has its own
    private var localUserID: String {
        let localUserUID = localUserUID
        return rawProvider.localUserID(for: localUserUID)
            ?? SHA256.hash(data: Data(localUserUID.uuidString.utf8))
                .map { String(format: "%02X", $0) }
                .joined()
    }

    private static let localUserUIDKey = "XTLLocalUserUID"
    static let providerIDKey = "XTLADIProviderID"
    /// The machine that the stored provisioning was made for.
    private static let provisionedClientInfoKey = "XTLProvisionedClientInfo"
    private static let provisioningKey = "XTLProvisioningInfo"
    private static let routingInfoKey = "XTLRoutingInfo"

    private struct GSARequest<T: Encodable>: Encodable {
        let header: [String: String] = [:]
        let request: T

        private enum CodingKeys: String, CodingKey {
            case header = "Header"
            case request = "Request"
        }
    }

    private struct StartProvisioningRequest: Encodable {}
    private struct StartProvisioningResponse: Decodable {
        let spim: String
    }

    private struct EndProvisioningRequest: Encodable {
        let cpim: String
    }
    private struct EndProvisioningResponse: Decodable {
        let ptm: String // base64
        let tk: String // base64
        let rinfo: String // number (u64)

        private enum CodingKeys: String, CodingKey {
            case ptm
            case tk
            case rinfo = "X-Apple-I-MD-RINFO"
        }
    }

    private static let encoder: PropertyListEncoder = {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        return encoder
    }()

    private func clientInfo() async throws -> ClientInfoWithUserAgent {
        if let clientInfo = _clientInfo.value { return clientInfo }
        let clientInfo = try await rawProvider.clientInfo()
        _clientInfo.setValue(clientInfo)
        return clientInfo
    }

    private func sendRequest<Request: Encodable, Response: Decodable>(
        endpoint: GrandSlamEndpoint,
        step: String,
        request: Request
    ) async throws -> Response {
        let endpointURL = try await lookupManager.fetchURL(forEndpoint: endpoint)

        let body = try Self.encoder.encode(GSARequest(request: request))

        var request = HTTPRequest(url: endpointURL)
        request.method = .post
        request.headerFields = [
            .contentType: "text/x-xml-plist",
            .acceptLanguage: "en_US",
            .init(AnisetteData.localUserIDKey)!: self.localUserID,
        ]
        request.headerFields[.init("X-MMe-Country")!] = Locale.current.region?.identifier

        for (key, value) in try await deviceInfo().dictionary {
            request.headerFields[.init(key)!] = value
        }

        let (_, response) = try await self.httpClient.makeRequest(request, body: body, ephemeral: true)

        return try GrandSlamOperationError.withContext("\(step), \(rawProvider.providerID)") {
            try GrandSlamOperationDecoder<Response>.decode(data: response)
        }
    }

    private func endProvisioning(
        session: RawADIProvisioningSession,
        cpim: Data
    ) async throws -> (routingInfo: UInt64, provisioningInfo: Data) {
        let resp: EndProvisioningResponse = try await sendRequest(
            endpoint: .lookup(\.midFinishProvisioning),
            step: "finish provisioning",
            request: EndProvisioningRequest(cpim: cpim.base64EncodedString())
        )

        guard let rinfo = UInt64(resp.rinfo),
              let ptm = Data(base64Encoded: resp.ptm),
              let tk = Data(base64Encoded: resp.tk)
            else { throw ADIError.badEndResponse }

        let provisioningInfo = try await session.endProvisioning(
            routingInfo: rinfo, ptm: ptm, tk: tk
        )

        return (rinfo, provisioningInfo)
    }

    private func provision() async throws -> (routingInfo: UInt64, provisioningInfo: Data) {
        let resp: StartProvisioningResponse = try await sendRequest(
            endpoint: .lookup(\.midStartProvisioning),
            step: "start provisioning",
            request: StartProvisioningRequest()
        )
        guard let spim = Data(base64Encoded: resp.spim) else { throw ADIError.badStartResponse }
        let (session, cpim) = try await rawProvider.startProvisioning(spim: spim, userID: localUserUID)
        return try await endProvisioning(session: session, cpim: cpim)
    }

    private func fetchAnisetteData(
        routingInfo: UInt64,
        provisioningInfo: Data
    ) async throws -> AnisetteData {
        let requestTime = Date()
        var routingInfo = routingInfo
        let (mid, otp) = try await rawProvider.requestOTP(
            userID: localUserUID,
            routingInfo: &routingInfo,
            provisioningInfo: provisioningInfo
        )
        return AnisetteData(
            clientTime: requestTime,
            routingInfo: routingInfo,
            machineID: mid.base64EncodedString(),
            localUserID: self.localUserID,
            oneTimePassword: otp.base64EncodedString(),
            deviceInfo: try await deviceInfo(),
        )
    }

    public func resetProvisioning() async {
        startNewDevice()
    }

    /// Forgets this device and starts a new one, device ID included: otherwise Apple sees the same
    /// device come back as another machine, e.g. a Mac that is now a Windows PC. That is a likely
    /// cause of refused logins (-29004, "environment mismatch"), though not a confirmed one.
    private func startNewDevice() {
        let localUserUID = UUID()
        _localUserUID.setValue(localUserUID)
        try? storage.setString(localUserUID.uuidString, forKey: Self.localUserUIDKey)
        try? storage.setData(nil, forKey: Self.provisioningKey)
        try? storage.setString(nil, forKey: Self.routingInfoKey)
    }

    /// Starts a new device if the stored one was made as another machine, e.g. the older Mac that
    /// earlier versions presented: Apple refuses those logins (-29004). Ends the current login.
    func replaceOutdatedDevice() async throws {
        let current = try await clientInfo().clientInfo
        guard try storage.string(forKey: Self.provisionedClientInfoKey) != current else { return }
        startNewDevice()
    }

    public var providerID: String? { rawProvider.providerID }

    public func provisioningData() -> ProvisioningData? {
        guard let provisioningInfo = try? storage.data(forKey: Self.provisioningKey),
              let routingInfoString = try? storage.string(forKey: Self.routingInfoKey),
              let routingInfo = UInt64(routingInfoString)
        else { return nil }
        return ProvisioningData(
            localUserUID: localUserUID,
            routingInfo: routingInfo,
            adiPb: provisioningInfo
        )
    }

    public func fetchAnisetteData() async throws -> AnisetteData {
        if let provisioningInfo = try storage.data(forKey: Self.provisioningKey),
                  let routingInfoString = try storage.string(forKey: Self.routingInfoKey),
                  let routingInfo = UInt64(routingInfoString) {
            do {
                return try await fetchAnisetteData(
                    routingInfo: routingInfo,
                    provisioningInfo: provisioningInfo
                )
            } catch is any StaleProvisioningError {
                // The stored provisioning was refused (made with a server that is gone, or no
                // longer valid): provision again, once.
                try? storage.setData(nil, forKey: Self.provisioningKey)
                try? storage.setString(nil, forKey: Self.routingInfoKey)
            }
        }

        let (rinfo, data) = try await provision()

        try self.storage.setData(data, forKey: Self.provisioningKey)
        try self.storage.setString("\(rinfo)", forKey: Self.routingInfoKey)
        try self.storage.setString(try await clientInfo().clientInfo, forKey: Self.provisionedClientInfoKey)

        return try await fetchAnisetteData(
            routingInfo: rinfo,
            provisioningInfo: data
        )
    }

    public func deviceInfo() async throws -> DeviceInfo {
        let clientInfo = try await clientInfo()
        return DeviceInfo(
            deviceID: localUserUID.uuidString,
            clientInfo: clientInfo.clientInfo,
            akdUserAgent: clientInfo.akdUserAgent,
        )
    }

}

public struct ADIError: Error, CustomStringConvertible {
    public var code: Int

    public var description: String {
        switch code {
        case -45061:
            return """
            You were logged out. Please log in again with `xtool auth`.

            If you see this repeatedly, please file an issue at https://github.com/xtool-org/xtool/issues/new/choose
            """
        default:
            return """
            Apple Anisette library returned error \(code). Please try logging in again with `xtool auth`.

            If this problem persists, file an issue at https://github.com/xtool-org/xtool/issues/new/choose
            """
        }
    }
}
