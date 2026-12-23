#if !os(Android)
import ConcurrencyExtras
import Dependencies
import Foundation

/// Where the anisette data that Apple's login wants comes from.
public enum AnisetteSource: Hashable, Sendable {
    /// Made in this process.
    case onDevice
    /// Made by an `xtool-adi serve` (or another Mac-style anisette v3 server).
    case server(URL)
    /// The public Mac servers.
    case publicServers

    var rawProvider: any RawADIProvider {
        switch self {
        case .onDevice: NativeADIProvider()
        case .server(let url): NativeADIProvider(server: OmnisetteADIProvider(servers: [url]))
        case .publicServers: OmnisetteADIProvider(servers: OmnisetteADIProvider.defaultServers)
        }
    }

    /// Whether Apple sees the same device with both, so the login survives a switch.
    public func sharesLogin(with other: AnisetteSource) -> Bool {
        rawProvider.providerID == other.rawProvider.providerID
    }

    /// Asks the anisette server at `url` who it is: throws if there's none.
    public static func checkServer(at url: URL) async throws {
        _ = try await OmnisetteADIProvider(servers: [url]).clientInfo()
    }
}

/// An anisette provider whose source can change while the app runs.
public final class SelectableAnisetteProvider: AnisetteDataProvider {
    private struct State {
        var source: AnisetteSource
        var provider: ADIDataProvider?
    }

    private let state: LockIsolated<State>

    public init(source: AnisetteSource) {
        state = LockIsolated(State(source: source))
    }

    public func select(_ source: AnisetteSource) {
        state.withValue {
            guard $0.source != source else { return }
            $0 = State(source: source)
        }
    }

    /// Made on first use, once the app's own dependencies are in place.
    private var current: ADIDataProvider {
        state.withValue { state in
            if let provider = state.provider { return provider }
            let provider = withDependencies {
                $0.rawADIProvider = state.source.rawProvider
            } operation: {
                ADIDataProvider()
            }
            state.provider = provider
            return provider
        }
    }

    public var providerID: String? { current.providerID }
    public func resetProvisioning() async { await current.resetProvisioning() }
    /// Call before logging in: see `ADIDataProvider.replaceOutdatedDevice`.
    public func replaceOutdatedDevice() async throws { try await current.replaceOutdatedDevice() }
    public func provisioningData() -> ProvisioningData? { current.provisioningData() }
    public func deviceInfo() async throws -> DeviceInfo { try await current.deviceInfo() }
    public func fetchAnisetteData() async throws -> AnisetteData { try await current.fetchAnisetteData() }
}
#endif
