//
//  ProfileManager.swift
//  XKit
//
//  Created by Kabir Oberai on 25/03/21.
//  Copyright © 2021 Kabir Oberai. All rights reserved.
//

import Foundation
import SwiftyMobileDevice

/// The provisioning profiles on a device. iOS keeps them apart from the apps they came with.
final class ProfileManager {
    enum Error: LocalizedError, Equatable {
        case refused(name: String, status: String)

        var errorDescription: String? {
            switch self {
            case .refused(let name, let status): "The device refused the profile “\(name)” (\(status))."
            }
        }
    }

    private let client: MISAgentClient

    init(connection: Connection) async throws {
        client = try await connection.startClient()
    }

    /// Those that can be read
    func profiles() throws -> [ProfileIdentity.Profile] {
        try client.profiles().compactMap { try? ProfileIdentity.Profile(data: $0) }
    }

    /// Adds a profile. Apps that have an older one take this one from then on, if it allows as much.
    func install(_ profile: ProfileIdentity.Profile) throws {
        do {
            try client.install(profile: profile.data)
        } catch MISAgentClient.Error.requestFailed {
            let status = "0x" + String(UInt32(bitPattern: client.statusCode), radix: 16)
            throw Error.refused(name: profile.name, status: status)
        }
    }

    func remove(_ profile: ProfileIdentity.Profile) throws {
        if let uuid = profile.uuid { try client.removeProfile(withUUID: uuid) }
    }
}
