//
//  DeveloperServicesProvisioningOperation.swift
//  XKit
//
//  Created by Kabir Oberai on 12/10/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import Dependencies
import XUtils

public struct ProvisioningInfo: Sendable {
    public let newBundleID: String
    public let entitlements: Entitlements
    public let mobileprovision: Mobileprovision
}

public struct DeveloperServicesProvisioningOperation: DeveloperServicesOperation {

    public struct Response {
        public let signingInfo: SigningInfo
        public let provisioningDict: [URL: ProvisioningInfo]
    }

    @Dependency(\.signingInfoManager) private var signingInfoManager

    public let context: SigningContext
    public let app: URL
    public let confirmRevocation: @Sendable ([DeveloperServicesCertificate]) async -> Bool
    public let progress: @Sendable (Double) -> Void
    public init(
        context: SigningContext,
        app: URL,
        confirmRevocation: @escaping @Sendable ([DeveloperServicesCertificate]) async -> Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) {
        self.context = context
        self.app = app
        self.confirmRevocation = confirmRevocation
        self.progress = progress
    }

    public func perform() async throws -> Response {
        progress(0/3)
        let fetchCertificate = DeveloperServicesFetchCertificateOperation(
            context: self.context,
            confirmRevocation: confirmRevocation
        )

        // Like Xcode, keep using the profiles made for the same app, device and certificate.
        // The certificate is still checked, since another computer may have revoked it.
        var checkedSigningInfo: SigningInfo?
        if let saved = signingInfoManager[context.auth.identityID],
           let cached = await addAppOperation(signingInfo: saved).cachedProvisioning() {
            let signingInfo = try await fetchCertificate.perform()
            if signingInfo.certificate.serialNumber() == saved.certificate.serialNumber() {
                progress(3/3)
                return .init(signingInfo: signingInfo, provisioningDict: cached)
            }
            StepTimer.note("Not reusing the profile: the certificate was replaced")
            checkedSigningInfo = signingInfo
        }

        // The profile needs both the device and the certificate, but they don't need each other.
        async let device: Void = DeveloperServicesAddDeviceOperation(context: context).perform()
        let signingInfo = if let checkedSigningInfo {
            checkedSigningInfo
        } else {
            try await fetchCertificate.perform()
        }
        progress(1/3)
        try await device

        progress(2/3)
        let provisioningDict = try await addAppOperation(signingInfo: signingInfo).perform()

        progress(3/3)
        return .init(signingInfo: signingInfo, provisioningDict: provisioningDict)
    }

    private func addAppOperation(signingInfo: SigningInfo) -> DeveloperServicesAddAppOperation {
        DeveloperServicesAddAppOperation(context: context, signingInfo: signingInfo, root: app)
    }

}
