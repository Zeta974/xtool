//
//  GrandSlamOperationRequest.swift
//  XKit
//
//  Created by Kabir Oberai on 19/11/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation

struct GrandSlamOperationError: Error, LocalizedError {
    let code: Int
    let message: String
    /// What Apple refused, e.g. "init, mac-local": the login step and where the anisette came from.
    /// The same code can come from several steps, so users' reports need it.
    var context: String?

    var errorDescription: String? {
        "\(message) (\(code)\(context.map { "; \($0)" } ?? ""))"
    }

    /// Runs `body`, adding `context` to Apple's error.
    static func withContext<T>(_ context: @autoclosure () -> String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch var error as Self {
            error.context = context()
            throw error
        }
    }
}

struct GrandSlamOperationResponseStatusWrapper: Decodable {
    struct Status: Decodable {
        let errorCode: Int
        let errorMessage: String

        private enum CodingKeys: String, CodingKey {
            case errorCode = "ec"
            case errorMessage = "em"
        }
    }
    let status: Status

    private enum CodingKeys: String, CodingKey {
        case status = "Status"
    }
}

struct GrandSlamOperationResponseWrapper<T: Decodable>: Decodable {
    let value: T
    private enum CodingKeys: String, CodingKey {
        case value = "Response"
    }
}

struct GrandSlamOperationDecoder<T: Decodable>: GrandSlamDataDecoder {
    static func decode(data: Data) throws -> T {
        let decoder = PropertyListDecoder()
        let status = try decoder.decode(
            GrandSlamOperationResponseWrapper<GrandSlamOperationResponseStatusWrapper>.self,
            from: data
        ).value.status
        guard status.errorCode == 0 else {
            throw GrandSlamOperationError(code: status.errorCode, message: status.errorMessage)
        }
        return try decoder.decode(GrandSlamOperationResponseWrapper<T>.self, from: data).value
    }
}

protocol GrandSlamOperationRequest: GrandSlamRequest
    where Decoder == GrandSlamOperationDecoder<Value> {
    associatedtype Value: Decodable

    static var operation: String { get }

    var username: String { get }
    var parameters: [String: Any] { get }
}

extension GrandSlamOperationRequest {

    static var endpoint: GrandSlamEndpoint { .lookup(\.gsService) }

    func configure(request: inout HTTPRequest, anisetteData: AnisetteData) {
        request.headerFields[.accept] = "*/*"
        request.headerFields[.userAgent] = anisetteData.deviceInfo.akdUserAgent
    }

    func content(anisetteData: AnisetteData) -> GrandSlamRequestContent {
        var clientData: [String: Any] = [
            "bootstrap": true,
            "icscrec": true,
            "pbe": false,
            "prkgen": true,
            "svct": "iCloud",
            "loc": AnisetteData.localeIdentifier(for: .current)
        ]
        clientData.merge(anisetteData.dictionary) { _, b in b }

        var request: [String: Any] = [
            "o": Self.operation,
            "u": username,
            "cpd": clientData
        ]
        request.merge(parameters) { _, b in b }

        let body = [
            "Header": ["Version": "1.0.1"],
            "Request": request
        ]
        return .post(body)
    }

}
