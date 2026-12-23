import Dependencies
import Foundation
import RCodesign

/// Signs code that this app itself wants to load. iOS only loads code signed by the app's own team, with a
/// certificate that the app's profile has.
public struct RunningAppSigner: Sendable {
    public enum Error: LocalizedError, Equatable {
        case noProfile
        case noCertificate

        public var errorDescription: String? {
            switch self {
            case .noProfile: "This copy of xtool has no provisioning profile, so it can't load code that it makes."
            case .noCertificate: """
                Swift packages need the certificate that this copy of xtool was signed with, and it isn't here. Install \
                xtool again with `xtool dev`, which hands it over, or add the certificate in Settings › Signing accounts.
                """
            }
        }
    }

    private let identity: RCodesign.Identity

    /// - Parameter certificates: More certificates with their keys to choose from, as .p12 or PEM files
    public init(certificates: [Data] = []) throws {
        guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? ProfileIdentity.Profile(data: Data(contentsOf: file))
        else { throw Error.noProfile }
        try self.init(profile: profile, certificates: certificates)
    }

    init(profile: ProfileIdentity.Profile, certificates: [Data]) throws {
        @Dependency(\.signingInfoManager) var signingInfoManager
        let known = [try? signingInfoManager.info(forIdentityID: profile.teamID)]
            + certificates.map { try? SigningInfo(file: $0, password: nil) }
        for info in known.compactMap({ $0 }) {
            let certificate = try info.certificate.data()
            guard profile.certificates.contains(certificate) else { continue }
            identity = .certificate(certificateDER: certificate, privateKeyPEM: info.privateKey.data)
            return
        }
        throw Error.noCertificate
    }

    public func sign(library: URL) throws {
        try RCodesign.sign(
            at: library, identity: identity,
            options: .init(identifier: library.deletingPathExtension().lastPathComponent)
        )
    }
}
