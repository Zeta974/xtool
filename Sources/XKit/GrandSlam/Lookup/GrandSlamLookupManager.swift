//
//  GrandSlamLookupManager.swift
//  XKit
//
//  Created by Kabir Oberai on 19/11/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import Dependencies
import HTTPTypesFoundation

actor GrandSlamLookupManager {

    private static let lookupURL = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!

    private struct Response: Decodable {
        let urls: GrandSlamEndpoints
    }

    private let decoder = PropertyListDecoder()
    private var endpoints: GrandSlamEndpoints?

    @Dependency(\.anisetteDataProvider) var anisetteDataProvider
    @Dependency(\.httpClient) var httpClient

    init() {}

    private func performLookup() async throws -> GrandSlamEndpoints {
        let deviceInfo = try await anisetteDataProvider.deviceInfo()

        var request = HTTPRequest(url: Self.lookupURL)
        request.headerFields = [
            .userAgent: deviceInfo.akdUserAgent,
            .init(AnisetteData.iLocaleKey)!: AnisetteData.localeIdentifier(for: .current),
            .init(AnisetteData.timeZoneKey)!: TimeZone.current.identifier,
            .init("X-Apple-I-TimeZone-Offset")!: "\(TimeZone.current.secondsFromGMT())"
        ]
        request.headerFields[.init("X-MMe-Country")!] = Locale.current.region?.identifier

        for (key, value) in deviceInfo.dictionary {
            request.headerFields[.init(key)!] = value
        }

        let body = try await fetch(request)

        return try self.decoder.decode(Response.self, from: body).urls
    }

    /// Apple's lookup server sometimes answers 503 for a moment (upstream xtool #540).
    private func fetch(_ request: HTTPRequest) async throws -> Data {
        var delay: Duration = .milliseconds(400)
        while true {
            do {
                return try await httpClient.makeRequest(request, ephemeral: true).body
            } catch let error as HTTPResponseError where error.status.code == 503 && delay <= .seconds(4) {
                try await Task.sleep(for: delay)
                delay *= 2
            }
        }
    }

    private func fetchEndpoints() async throws -> GrandSlamEndpoints {
        if let endpoints = endpoints { return endpoints }
        let endpoints = try await performLookup()
        self.endpoints = endpoints
        return endpoints
    }

    func fetchURL(forEndpoint endpoint: GrandSlamEndpoint) async throws -> URL {
        switch endpoint {
        case .lookup(let keyPath):
            let endpoints = try await fetchEndpoints()
            return URL(string: endpoints[keyPath: keyPath])!
        case .url(let url):
            return url
        }
    }

}
