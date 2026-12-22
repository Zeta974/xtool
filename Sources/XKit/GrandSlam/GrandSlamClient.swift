//
//  GrandSlamClient.swift
//  XKit
//
//  Created by Kabir Oberai on 19/11/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation
import Dependencies

struct GrandSlamClient: Sendable {

    private let encoder = PropertyListEncoder()

    private let lookupManager = GrandSlamLookupManager()

    @Dependency(\.anisetteDataProvider) var anisetteDataProvider
    @Dependency(\.httpClient) var httpClient

    init() {}

    private func step(of request: any GrandSlamRequest.Type) -> String {
        (request as? any GrandSlamOperationRequest.Type)?.operation ?? "\(request)"
    }

    func send<R: GrandSlamRequest>(_ request: R) async throws -> R.Decoder.Value {
        var anisetteData = try await anisetteDataProvider.fetchAnisetteData()
        if R.isForXcode { anisetteData = anisetteData.forXcode }
        let url = try await lookupManager.fetchURL(forEndpoint: R.endpoint)

        let content = request.content(anisetteData: anisetteData)
        var httpRequest = HTTPRequest(method: content.httpMethod, url: url)
        httpRequest.headerFields[.contentType] = "text/x-xml-plist"
        httpRequest.headerFields[.init(DeviceInfo.clientInfoKey)!] = anisetteData.deviceInfo.clientInfo
        // Apple's own client sends these as headers too, not only in the body. Without the machine
        // ID, the login answers HTTP 503 to a current Mac (`<macOS;...>`).
        httpRequest.headerFields[.init(AnisetteData.machineIDKey)!] = anisetteData.machineID
        httpRequest.headerFields[.init(DeviceInfo.deviceIDKey)!] = anisetteData.deviceInfo.deviceID
        let body: Data? = switch content {
        case .get:
            nil
        case .data(let body, _, .xml):
            try PropertyListSerialization.data(
                fromPropertyList: body, format: .xml, options: 0
            )
        case .data(let body, _, .json):
            try JSONSerialization.data(withJSONObject: body)
        }
        request.configure(request: &httpRequest, anisetteData: anisetteData)

        // GrandSlam doesn't seem to like reused (keep-alive) connections so create a
        // new one for each request. cf https://github.com/rileytestut/AltSign/pull/52
        // Apple's login service often answers 503 for a while (throttling); a later try usually
        // goes through, so wait and retry before giving up.
        var delay: Duration = .seconds(10)
        while true {
            do {
                let resp = try await httpClient.makeRequest(httpRequest, body: body, ephemeral: true)
                return try GrandSlamOperationError.withContext(
                    "\(step(of: R.self)), \(anisetteDataProvider.providerID ?? "unknown anisette")"
                ) {
                    try R.Decoder.decode(data: resp.body)
                }
            } catch let error as HTTPResponseError where error.status.code == 503 && delay <= .seconds(40) {
                try await Task.sleep(for: delay)
                delay *= 2
            }
        }
    }

}
