import Foundation
import Dependencies
import XUtils

/// Provisions and codesigns.
public struct AutoSigner {

    @Dependency(\.signer) private var signer

    public enum Error: LocalizedError {
        case errorReading(String)
        case errorWriting(String)

        public var errorDescription: String? {
            switch self {
            case .errorReading(let file):
                return "\(file)".withCString {
                    String.localizedStringWithFormat(
                        NSLocalizedString(
                            "signer.error.error_reading", value: "Error while reading %s", comment: ""
                        ), $0
                    )
                }
            case .errorWriting(let file):
                return "\(file)".withCString {
                    String.localizedStringWithFormat(
                        NSLocalizedString(
                            "signer.error.error_writing", value: "Error while writing %s", comment: ""
                        ), $0
                    )
                }
            }
        }
    }

    private enum Provisioning {
        case developerServices(SigningContext, confirm: @Sendable ([DeveloperServicesCertificate]) async -> Bool)
        case profiles(ProfileIdentity, udid: String?, leftOut: @Sendable ([String]) -> Void)
    }

    private let provisioning: Provisioning

    public init(
        context: SigningContext,
        confirmRevocation: @escaping @Sendable ([DeveloperServicesCertificate]) async -> Bool
    ) {
        provisioning = .developerServices(context, confirm: confirmRevocation)
    }

    /// Signs without an Apple ID. `leftOut` gets the entitlements that the profiles don't have, if any.
    public init(
        identity: ProfileIdentity,
        udid: String?,
        leftOut: @escaping @Sendable ([String]) -> Void
    ) {
        provisioning = .profiles(identity, udid: udid, leftOut: leftOut)
    }

    private func provision(
        _ app: URL,
        progress: @escaping @Sendable (Double?) -> Void
    ) async throws -> (SignerIdentity, [URL: ProvisioningInfo]) {
        switch provisioning {
        case .developerServices(let context, let confirmRevocation):
            let response = try await StepTimer.measure("Provision") {
                try await DeveloperServicesProvisioningOperation(
                    context: context,
                    app: app,
                    confirmRevocation: confirmRevocation,
                    progress: progress
                ).perform()
            }
            let info = response.signingInfo
            return (.real(info.certificate, info.privateKey), response.provisioningDict)
        case .profiles(let identity, let udid, let leftOut):
            let response = try await ProfileProvisioningOperation(identity: identity, udid: udid, app: app).perform()
            if !response.leftOut.isEmpty { leftOut(response.leftOut) }
            return (identity.signerIdentity, response.provisioningDict)
        }
    }

    public func sign(
        app: URL,
        status: @escaping (String) -> Void,
        progress: @escaping @Sendable (Double?) -> Void,
        didProvision: @escaping () throws -> Void = {}
    ) async throws -> String {
        status(NSLocalizedString("signer.provisioning", value: "Provisioning", comment: ""))
        let (identity, provisioningDict) = try await provision(app, progress: progress)
        guard let mainInfo = provisioningDict[app] else {
            throw Error.errorReading("app bundle ID")
        }

        try didProvision()

        for (url, info) in provisioningDict {
            let infoPlist = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: infoPlist),
                let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { throw Error.errorReading(infoPlist.lastPathComponent) }
            let nsDict = NSMutableDictionary(dictionary: dict)
            if let bundleID = dict["CFBundleIdentifier"] as? String {
                Self.renameBackgroundTasks(in: nsDict, from: bundleID, to: info.newBundleID)
            }
            nsDict["CFBundleIdentifier"] = info.newBundleID
            guard nsDict.write(to: infoPlist, atomically: true) else {
                throw Error.errorWriting(infoPlist.lastPathComponent)
            }

            let profURL = url.appendingPathComponent("embedded.mobileprovision")
            if profURL.exists {
                try FileManager.default.removeItem(at: profURL)
            }
            try info.mobileprovision.data().write(to: profURL)
        }

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let entitlements = try provisioningDict.mapValues { try encoder.encode($0.entitlements) }

        status(NSLocalizedString("signer.signing", value: "Signing", comment: ""))
        try await StepTimer.measure("Sign") {
            try await signer.sign(
                app: app,
                identity: identity,
                entitlementMapping: entitlements,
                deep: true,
                progress: progress
            )
        }
        progress(1)

        return mainInfo.newBundleID
    }

    /// Gives the background tasks in an Info.plist the app's new bundle ID.
    ///
    /// iOS refuses continued processing tasks whose identifiers don't start with the app's bundle ID.
    /// The other kinds can be called anything, so those that aren't patterns keep their names: the
    /// app may have them in its code.
    static func renameBackgroundTasks(in info: NSMutableDictionary, from old: String, to new: String) {
        let key = "BGTaskSchedulerPermittedIdentifiers"
        guard old != new, let identifiers = info[key] as? [String] else { return }
        let renamed = identifiers
            .filter { $0.hasPrefix("\(old).") && $0.hasSuffix(".*") }
            .map { new + $0.dropFirst(old.count) }
        info[key] = identifiers + renamed
    }

}
