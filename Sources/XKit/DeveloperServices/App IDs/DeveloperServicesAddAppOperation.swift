//
//  DeveloperServicesAddAppOperation.swift
//  XKit
//
//  Created by Kabir Oberai on 14/10/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import Dependencies

public struct DeveloperServicesAddAppOperation: DeveloperServicesOperation {

    @Dependency(\.signer) private var signer

    public enum Error: LocalizedError, CustomStringConvertible {
        case invalidApp(URL)
        case tooManyAppGroups(bundleID: String, groups: [DeveloperServicesAppGroup.GroupID])

        public var errorDescription: String? {
            description
        }

        public var description: String {
            switch self {
            case .invalidApp(let url):
                "Invalid app: \(url.path)"
            case .tooManyAppGroups(let bundleID, let groups):
                """
                App '\(bundleID)' requests multiple app groups: \(groups.map(\.rawValue).joined(separator: ", ")), \
                which is not permitted when using a free team.
                """
            }
        }
    }

    private let cache = ProvisioningCache()

    public let context: SigningContext
    public let signingInfo: SigningInfo
    public let root: URL
    public init(context: SigningContext, signingInfo: SigningInfo, root: URL) {
        self.context = context
        self.signingInfo = signingInfo
        self.root = root
    }

    /// The bundle ID and entitlements that the app was built with.
    private func buildInfo(of app: URL) async throws -> (bundleID: String, entitlements: Data?) {
        let infoURL = app.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
            let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = dict["CFBundleIdentifier"] as? String,
            let executable = dict["CFBundleExecutable"] as? String else {
            throw Error.invalidApp(app)
        }
        // if the executable doesn't already have entitlements, that's
        // okay. We don't have to throw an error.
        let entitlements = try? await signer.analyze(executable: app.appendingPathComponent(executable))
        return (bundleID, entitlements)
    }

    /// Registers the app and creates a profile. Returns the resultant entitlements as well as
    /// the profile (note that the profile does not necessarily include all of the entitlements
    /// that the app has).
    private func addApp(
        _ app: URL,
        isFreeTeam: Bool
    ) async throws -> ProvisioningInfo {
        let (bundleID, entitlementsData) = try await buildInfo(of: app)

        var entitlements: Entitlements
        if let entitlementsData,
            let decodedEntitlements = try? PropertyListDecoder().decode(Entitlements.self, from: entitlementsData) {
            entitlements = decodedEntitlements

            if isFreeTeam {
                // re-assign rather than using updateEntitlements since the latter will
                // retain unrecognized entitlements
                let filtered = try entitlements.entitlements().filter { $0.anyCapability?.isFree != false }
                if let groups = filtered.lazy.compactMap({ $0 as? AppGroupEntitlement }).first?.rawValue,
                    groups.count > 1 {
                    throw Error.tooManyAppGroups(bundleID: bundleID, groups: groups)
                }
                entitlements = try Entitlements(entitlements: filtered)
            }
        } else {
            entitlements = try Entitlements(entitlements: [])
        }

        let appID = try await DeveloperServicesRegisterAppOperation(
            context: context,
            identifier: ProvisioningIdentifiers.identifier(fromSanitized: bundleID, context: context),
            name: ProvisioningIdentifiers.appName(fromSanitized: bundleID),
            entitlements: entitlements
        ).perform()
        let newBundleID = appID.attributes!.identifier!

        let teamID = try signingInfo.certificate.teamID()
        try entitlements.update(
            teamID: .init(rawValue: teamID),
            bundleID: newBundleID
        )
        // set get-task-allow to YES, required for dev certs
        try entitlements.updateEntitlements { ents in
            if let getTaskAllow = ents.firstIndex(where: { $0 is GetTaskAllowEntitlement }) {
                ents[getTaskAllow] = GetTaskAllowEntitlement(rawValue: true)
            } else {
                ents.append(GetTaskAllowEntitlement(rawValue: true))
            }
        }

        if var entitlementsArray = try? entitlements.entitlements(),
            let groupsIdx = entitlementsArray.firstIndex(where: { $0 is AppGroupEntitlement }),
            let groupsEntitlement = entitlementsArray[groupsIdx] as? AppGroupEntitlement {
            let groups = groupsEntitlement.rawValue

            if let operation = DeveloperServicesAssignAppGroupsOperation(
                context: self.context,
                groupIDs: groups,
                appID: appID
            ) {
                let newGroups = try await operation.perform()
                entitlementsArray[groupsIdx] = AppGroupEntitlement(rawValue: newGroups)
                try entitlements.setEntitlements(entitlementsArray)
            }
        }

        let mobileprovision = try await DeveloperServicesFetchProfileOperation(
            context: self.context,
            bundleID: newBundleID,
            certificates: [signingInfo.certificate]
        ).perform()

        let info = ProvisioningInfo(
            newBundleID: newBundleID,
            entitlements: entitlements,
            mobileprovision: mobileprovision
        )
        cache.save(info, for: cacheKey(bundleID: bundleID, entitlements: entitlementsData))
        return info
    }

    private func cacheKey(bundleID: String, entitlements: Data?) -> ProvisioningCache.Key {
        ProvisioningCache.Key(
            bundleID: bundleID,
            entitlements: entitlements,
            identityID: context.auth.identityID,
            deviceUDID: context.targetDevice?.udid,
            certificateSerialNumber: signingInfo.certificate.serialNumber()
        )
    }

    /// What an earlier ``perform()`` returned for the same app + its extensions, if it's recent
    /// enough for all of them.
    func cachedProvisioning() async -> [URL: ProvisioningInfo]? {
        var provisioning: [URL: ProvisioningInfo] = [:]
        for app in appBundles {
            guard let (bundleID, entitlements) = try? await buildInfo(of: app),
                  let info = cache.info(for: cacheKey(bundleID: bundleID, entitlements: entitlements))
            else { return nil }
            provisioning[app] = info
        }
        return provisioning
    }

    /// The app and its extensions.
    private var appBundles: [URL] { [root] + root.appExtensions }

    /// Registers the app + its extensions, returning the profile and entitlements of each
    public func perform() async throws -> [URL: ProvisioningInfo] {
        let apps = appBundles
        let isFreeTeam = try await context.auth.team()?.isFree == true

        return try await withThrowingTaskGroup(
            of: (URL, ProvisioningInfo).self,
            returning: [URL: ProvisioningInfo].self
        ) { group in
            for app in apps {
                group.addTask {
                    let info = try await addApp(app, isFreeTeam: isFreeTeam)
                    return (app, info)
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

}
