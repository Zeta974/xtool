import Dependencies
import Foundation
import RCodesign

/// Signs code that this app itself wants to load. iOS only loads code signed by the app's own team, with a
/// certificate that the app's profile has.
public struct RunningAppSigner: Sendable {
    public enum Error: LocalizedError, Equatable {
        case noProfile
        case noCertificate
        case refused(String)

        public var errorDescription: String? {
            switch self {
            case .noProfile: "This copy of xtool has no provisioning profile, so it can't load code that it makes."
            case .noCertificate: """
                Swift packages need the certificate that this copy of xtool was signed with, and it isn't here. Install \
                xtool again with `xtool dev`, which hands it over, or add the certificate in Settings › Signing accounts.
                """
            case .refused(let details): "iOS doesn't accept the signature of code that xtool made (\(details))."
            }
        }
    }

    private let identity: RCodesign.Identity
    private let profile: ProfileIdentity.Profile

    /// - Parameter certificates: More certificates with their keys to choose from, as .p12 or PEM files
    public init(certificates: [Data] = []) throws {
        guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? ProfileIdentity.Profile(data: Data(contentsOf: file))
        else { throw Error.noProfile }
        try self.init(profile: profile, certificates: certificates)
    }

    init(profile: ProfileIdentity.Profile, certificates: [Data]) throws {
        self.profile = profile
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

    /// iOS looks for the app's profile by the name in the signature, so it has to be the app's bundle ID.
    public func sign(library: URL) throws {
        let identifier = Bundle.main.bundleIdentifier ?? library.deletingPathExtension().lastPathComponent
        let folder = library.deletingLastPathComponent().appendingPathComponent("signed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let signed = folder.appendingPathComponent(library.lastPathComponent)

        var refusal = try sign(library, as: identifier, entitlements: [:], to: signed)
        if refusal != nil, let app = Bundle.main.executableURL, let own = try RCodesign.entitlements(at: app) {
            refusal = try sign(library, as: identifier, entitlements: ["": own], to: signed)
        }
        if let refusal {
            throw Error.refused("\(refusal), signed as \(identifier), profile for \(profile.teamID).\(profile.bundleID)")
        }
        // A new file, because the system remembers what it knows about the signature of the old one.
        try FileManager.default.removeItem(at: library)
        try FileManager.default.moveItem(at: signed, to: library)
    }

    /// Gives the reason if the system doesn't take the signature.
    private func sign(
        _ library: URL, as identifier: String, entitlements: [String: Data], to output: URL
    ) throws -> String? {
        try? FileManager.default.removeItem(at: output)
        try RCodesign.sign(
            at: library, to: output, identity: identity,
            options: .init(identifier: identifier, entitlements: entitlements)
        )
        #if os(iOS)
        return Self.refusal(of: output)
        #else
        return nil
        #endif
    }

    #if os(iOS)
    /// Asks the system about a signature, as dyld does before it loads a library.
    private static func refusal(of library: URL) -> String? {
        guard let range = MachOFile(contentsOf: library)?.codeSignature else { return "no signature" }
        let file = open(library.path, O_RDONLY)
        guard file >= 0 else { return String(cString: strerror(errno)) }
        defer { close(file) }
        var signature = fsignatures_t()
        signature.fs_blob_start = UnsafeMutableRawPointer(bitPattern: range.lowerBound)
        signature.fs_blob_size = range.count
        return fcntl(file, F_ADDFILESIGS_RETURN, &signature) == -1 ? String(cString: strerror(errno)) : nil
    }
    #endif
}
