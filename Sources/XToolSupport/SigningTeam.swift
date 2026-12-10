import Foundation
import ArgumentParser
import XCLIUtils
import XKit
import XUtils

struct SigningTeamOptions: ParsableArguments {
    @Option(
        help: ArgumentHelp(
            "Apple Developer team to sign with: a team ID or name",
            discussion: """
            Like Xcode's team picker. Overrides the project's team (DEVELOPMENT_TEAM, or \
            teamID in xtool.yml) and the team chosen with `xtool auth team`.
            """,
            valueName: "team"
        )
    ) var team: String?
}

/// Picks the Apple Developer team to sign with, the way Xcode does: the team asked for on
/// the command line, else the project's team, else the account's default team.
struct SigningTeam {
    /// The auth token to sign with, switched to the chosen team.
    var token: AuthToken
    /// The chosen team, when the account's teams could be listed.
    var team: DeveloperServicesTeam?

    static func resolve(
        _ token: AuthToken,
        requested: String?,
        project projectTeamID: String? = nil
    ) async throws -> SigningTeam {
        guard case .xcode(var xcode) = token else {
            if requested != nil || projectTeamID != nil {
                d.out.print("note: An API key belongs to a single team, so xtool signs with the key's team.")
            }
            return SigningTeam(token: token, team: nil)
        }

        let teams: [DeveloperServicesTeam]
        do {
            teams = try await listTeams(xcode)
        } catch {
            if let requested {
                throw Console.Error("Could not list your teams to find '\(requested)': \(error)")
            }
            d.out.print("warning: Could not list your teams (\(error)); signing with team \(xcode.teamID).")
            return SigningTeam(token: token, team: nil)
        }

        let team: DeveloperServicesTeam?
        let reason: String
        if let requested {
            team = try find(requested, in: teams)
            reason = "--team"
        } else if let projectTeamID, projectTeamID != xcode.teamID {
            if let projectTeam = teams.first(where: { $0.id.rawValue == projectTeamID }) {
                team = projectTeam
                reason = "the project's team"
            } else {
                d.out.print("""
                warning: The project is set up for team \(projectTeamID), which \(xcode.appleID) \
                isn't a member of. Signing with your own team instead.
                """)
                team = teams.first { $0.id.rawValue == xcode.teamID }
                reason = "your default team"
            }
        } else {
            team = teams.first { $0.id.rawValue == xcode.teamID }
            reason = projectTeamID == nil ? "your default team" : "the project's team"
        }

        if let team {
            xcode.teamID = team.id.rawValue
            d.out.print("Signing with team \(describe(team)), \(reason).")
        } else {
            d.out.print("Signing with team \(xcode.teamID).")
        }
        return SigningTeam(token: .xcode(xcode), team: team)
    }

    static func listTeams(_ xcode: AuthToken.Xcode) async throws -> [DeveloperServicesTeam] {
        let client = DeveloperServicesClient(loginToken: DeveloperServicesLoginToken(
            adsid: xcode.adsid,
            token: xcode.token,
            expiry: xcode.expiry
        ))
        return try await client.send(DeveloperServicesListTeamsRequest())
    }

    /// Finds a team by ID, or by name (exact, then unambiguous partial match), ignoring case.
    static func find(_ query: String, in teams: [DeveloperServicesTeam]) throws -> DeveloperServicesTeam {
        let needle = query.lowercased()
        if let team = teams.first(where: { $0.id.rawValue.lowercased() == needle })
            ?? teams.first(where: { $0.name.lowercased() == needle }) {
            return team
        }
        let partial = teams.filter { $0.name.lowercased().contains(needle) }
        if partial.count == 1 {
            return partial[0]
        }
        let list = teams.map { "  \(describe($0))" }.joined(separator: "\n")
        if partial.isEmpty {
            throw Console.Error("No team matches '\(query)'. Your teams:\n\(list)")
        }
        throw Console.Error("Several teams match '\(query)'; use a team ID. Your teams:\n\(list)")
    }

    static func describe(_ team: DeveloperServicesTeam) -> String {
        "\(team.name) (\(team.id.rawValue), \(team.isFree ? "free" : "paid"))"
    }

    /// Before signing with a free team, says which of the app's entitlements will be left
    /// out, since a free team can't use them (Xcode shows these as errors).
    func warnAboutPaidEntitlements(in app: URL) async {
        guard let team, team.isFree else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: app.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return }

        var dropped: [(product: String, keys: [String])] = []
        for bundle in Self.bundles(in: app) {
            guard let keys = try? await Self.paidEntitlements(of: bundle), !keys.isEmpty else { continue }
            dropped.append((bundle.deletingPathExtension().lastPathComponent, keys))
        }
        guard !dropped.isEmpty else { return }
        let lines = dropped.map { product, keys in
            "  \(product): \(keys.map { EntitlementCatalog.displayName(forKey: $0) }.joined(separator: ", "))"
        }.joined(separator: "\n")
        d.out.print("""
        warning: \(team.name) is a free team, so these capabilities will be left out and the \
        features that use them won't work:
        \(lines)
        Sign with a paid team (--team) to keep them.
        """)
    }

    /// The app and its extensions.
    static func bundles(in app: URL) -> [URL] {
        let plugins = app.appendingPathComponent("PlugIns")
        let extensions = (try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "appex" }
            .sorted { $0.path < $1.path } ?? []
        return [app] + extensions
    }

    private static func paidEntitlements(of bundle: URL) async throws -> [String] {
        let infoData = try Data(contentsOf: bundle.appendingPathComponent("Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String,
              let data = try await d.signer.analyze(executable: bundle.appendingPathComponent(executable))
        else { return [] }
        return try EntitlementCatalog.paidKeys(inPlist: data)
    }
}
