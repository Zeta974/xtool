import Foundation
import ArgumentParser
import XCLIUtils
import XKit
import XUtils

struct DSCertificatesExportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Save the certificate xtool signs with, to use it in another xtool",
        discussion: """
        A free team has room for one tool's certificate, so two xtools (say one in Termux and \
        the iPhone app) revoke each other's, and apps signed with a revoked one stop opening. \
        Import this file in the other xtool to make both sign with the same certificate.

        The file includes the private key. Keep it private, and delete it once it's imported.
        """
    )

    @Argument(help: "Where to write the file, e.g. xtool-certificate.pem") var output: String

    func run() async throws {
        let data = try await SigningIdentityFile(auth: AuthToken.saved().authData()).export()
        let url = URL(fileURLWithPath: output)
        // Readable by others for no moment: the mode is set when the file is created.
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(
            atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { throw Console.Error("Could not write \(url.path)") }
        d.out.print("""
        Wrote \(url.path).
        In the iPhone app: Settings > Signing and profiles > Import a certificate.
        In another xtool: xtool ds certificates import <file>
        It includes the private key: delete it once it's imported.
        """)
    }
}

struct DSCertificatesImportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import",
        abstract: "Sign with a .p12 certificate, or with another xtool's (see `export`)",
        discussion: """
        The certificate must be an active development certificate of the team you're signed in to. \
        If a .p12 file has a password, xtool asks for it.
        """
    )

    @Argument(help: "A .p12 file, or one written by `xtool ds certificates export`") var file: String

    func run() async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        let identity = try SigningIdentityFile(auth: AuthToken.saved().authData())
        let certificate: Certificate
        do {
            certificate = try await identity.import(data)
        } catch SigningIdentityFile.Error.needsPassword {
            let password = try await Console.getPassword("Password of \(file): ")
            certificate = try await identity.import(data, password: password)
        }
        d.out.print("xtool now signs with \(try certificate.developerIdentity()) (\(certificate.serialNumber())).")
    }
}
