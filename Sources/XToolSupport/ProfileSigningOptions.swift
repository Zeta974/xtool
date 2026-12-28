import ArgumentParser
import Foundation
import XCLIUtils
import XKit

/// Signing without an Apple ID
struct ProfileSigningOptions: ParsableArguments {
    @Option(
        name: .long,
        help: ArgumentHelp("Sign with this .p12 certificate instead of an Apple ID. Needs --profile.", valueName: "file")
    ) var certificate: String?

    @Option(
        name: .customLong("profile"),
        help: ArgumentHelp(
            "A .mobileprovision made for the certificate. Repeat it if the app's extensions have their own.",
            valueName: "file"
        )
    ) var profiles: [String] = []

    func validate() throws {
        guard (certificate == nil) == profiles.isEmpty else {
            throw ValidationError("--certificate and --profile only work together.")
        }
    }

    /// Asks for the certificate's password if it has one. nil without the options.
    func identity() async throws -> ProfileIdentity? {
        guard let certificate else { return nil }
        let file = try Data(contentsOf: URL(fileURLWithPath: certificate))
        let profiles = try profiles.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        do {
            return try ProfileIdentity(certificate: file, profiles: profiles)
        } catch SigningIdentityFile.Error.needsPassword {
            let password = try await Console.getPassword("Password of \(certificate): ")
            return try ProfileIdentity(certificate: file, password: password, profiles: profiles)
        }
    }
}
