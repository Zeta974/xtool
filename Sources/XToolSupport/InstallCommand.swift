import XUtils
import Foundation
import XKit
import SwiftyMobileDevice
import ArgumentParser

struct InstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install an ipa file to your device",
        discussion: """
        The app is signed with the Apple ID you're logged in to. To sign without one, pass a certificate \
        and the provisioning profiles made for it, e.g.

          xtool install App.ipa --certificate cert.p12 --profile App.mobileprovision
        """
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Argument(
        help: "The path to a custom app/ipa to install"
    ) var path: String

    @OptionGroup var teamOptions: SigningTeamOptions

    @OptionGroup var profileOptions: ProfileSigningOptions

    func run() async throws {
        let identity: IntegratedInstaller.Identity
        if let profiles = try await profileOptions.identity() {
            identity = .profiles(profiles)
        } else {
            let signing = try await SigningTeam.resolve(try AuthToken.saved(), requested: teamOptions.team)
            await signing.warnAboutPaidEntitlements(in: URL(fileURLWithPath: path))
            identity = .developerServices(try signing.token.authData())
        }

        let client = try await connectionOptions.client()

        d.out.print("Installing to device: \(client.deviceName) (udid: \(client.udid))")

        let installDelegate = XToolInstallerDelegate()
        let installer = IntegratedInstaller(
            identity: identity,
            delegate: installDelegate
        )

        do {
            try await installer.install(
                app: URL(fileURLWithPath: path),
                udid: client.udid,
                lookupMode: .only(client.connectionType),
                configureDevice: false,
            )
            d.out.print("\nSuccessfully installed!")
        } catch let error as CancellationError {
            throw error
        } catch {
            d.out.print("\nError: \(error)")
            throw ExitCode.failure
        }
    }
}
