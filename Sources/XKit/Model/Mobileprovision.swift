//
//  Mobileprovision.swift
//  Supercharge
//
//  Created by Kabir Oberai on 07/10/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import SwiftASN1

/// A provisioning profile: a property list in a signed CMS message (RFC 5652).
public struct Mobileprovision: Sendable {

    public enum Error: Swift.Error {
        case invalidProfile
    }

    public struct Digest: Decodable {
        public let name: String
        public let uuid: String
        public let teamIdentifiers: [DeveloperServicesTeam.ID]
        public let creationDate: Date
        public let expirationDate: Date
        public let devices: [String]
        public let certificates: [Certificate]
        public let entitlements: Entitlements

        private enum CodingKeys: String, CodingKey {
            case name = "Name"
            case uuid = "UUID"
            case teamIdentifiers = "TeamIdentifier"
            case creationDate = "CreationDate"
            case expirationDate = "ExpirationDate"
            case devices = "ProvisionedDevices"
            case certificates = "DeveloperCertificates"
            case entitlements = "Entitlements"
        }
    }

    private let raw: Data
    /// The signed property list.
    private let content: Data

    public init(data: Data) throws {
        // Not with OpenSSL: on Android, some of its functions come from the BoringSSL in the
        // Swift SDK instead, which can't read what the others made.
        guard let message = try? BER.parse(Array(data)),
              let signedData = message.child(1)?.child(0),
              let content = signedData.child(2)?.child(1)?.child(0)?.octets,
              !content.isEmpty
        else { throw Error.invalidProfile }
        self.raw = data
        self.content = Data(content)
    }

    public func digest() throws -> Digest {
        try PropertyListDecoder().decode(Digest.self, from: digestData())
    }

    /// The property list inside the profile
    func digestData() throws -> Data {
        content
    }

    public func data() throws -> Data {
        raw
    }

}

extension ASN1Node {
    fileprivate func child(_ index: Int) -> ASN1Node? {
        guard case .constructed(let children) = content else { return nil }
        return children.dropFirst(index).first { _ in true }
    }

    /// The bytes of an octet string, which may be split into several.
    fileprivate var octets: [UInt8]? {
        guard identifier == .octetString else { return nil }
        switch content {
        case .primitive(let bytes): return Array(bytes)
        case .constructed(let parts):
            var bytes: [UInt8] = []
            for part in parts {
                guard let octets = part.octets else { return nil }
                bytes += octets
            }
            return bytes
        }
    }
}
