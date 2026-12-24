import ArgumentParser
import Foundation
import XCLIUtils
import XKit
import XUtils

struct RefreshCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "refresh",
        abstract: "Let installed apps open for longer, without installing them again",
        discussion: """
        Apps signed with a free account stop opening after 7 days, because their provisioning profile \
        expires. This gives the ones you signed a new profile. The apps and their data aren't touched.
        """
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Argument(help: ArgumentHelp(
        "The bundle IDs of the apps to refresh. All of your team's apps if there are none.", valueName: "bundle-id"
    ))
    var bundleIDs: [String] = []

    @OptionGroup var teamOptions: SigningTeamOptions

    @Flag(help: "Only show when the apps expire.") var list = false

    func run() async throws {
        let client = try await connectionOptions.client()
        let connection = try await Connection.connection(
            forUDID: client.udid, preferences: .init(lookupMode: .only(client.connectionType))
        ) { _ in }
        let refresher = AppRefresher(connection: connection)
        let apps = try await refresher.apps()
        guard !list else {
            if apps.isEmpty { d.out.print("There are no apps with a provisioning profile.") }
            for app in apps { d.out.print("\(Self.text(app.expirationDate))  \(app.name) (\(app.bundleID))") }
            return
        }

        let signing = try await SigningTeam.resolve(try AuthToken.saved(), requested: teamOptions.team)
        let auth = try signing.token.authData()
        let chosen = try choose(from: apps, teamID: signing.team?.id.rawValue ?? auth.identityID)
        var failed = false
        for app in chosen {
            do {
                let date = try await refresher.refresh(app, auth: auth)
                d.out.print("\(app.name) now opens until \(Self.text(date)).")
            } catch let error as CancellationError {
                throw error
            } catch {
                failed = true
                d.out.print("\(app.name) wasn't refreshed: \(error)", stream: .stderr)
            }
        }
        if failed { throw ExitCode.failure }
    }

    private func choose(from apps: [ProvisionedApp], teamID: String) throws -> [ProvisionedApp] {
        guard !bundleIDs.isEmpty else {
            let own = apps.filter { $0.teamID == teamID }
            guard !own.isEmpty else { throw Console.Error("None of the apps on the device are signed by team \(teamID).") }
            return own
        }
        return try bundleIDs.map { bundleID in
            // Free accounts install apps as XTL-<team>.<bundle ID>.
            guard let app = apps.first(where: { $0.bundleID == bundleID })
                ?? apps.first(where: { $0.bundleID == "XTL-\(teamID).\(bundleID)" })
            else { throw Console.Error("No app with a provisioning profile has the bundle ID '\(bundleID)'.") }
            guard app.teamID == teamID else {
                throw Console.Error("\(app.name) is signed by team \(app.teamID). Pick it with --team.")
            }
            return app
        }
    }

    private static func text(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
