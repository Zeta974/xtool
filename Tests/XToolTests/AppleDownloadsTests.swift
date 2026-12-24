import Dependencies
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing
@testable import XKit

@Suite struct AppleDownloadsTests {
    @Test func asksForTheListWithoutABody() async throws {
        let list = #"{"downloads":[{"name":"Xcode 26.3","files":[{"remotePath":"/Developer_Tools/X/X.xip"}]}]}"#
        let url = try await downloads { request, body in
            #expect(request.method == .post)
            #expect(request.headerFields[.contentType] == nil)
            #expect(body == nil)
            return (HTTPResponse(status: .ok), HTTPBody(list))
        } perform: { try await $0.url(forXcode: "26.3") }
        #expect(url.absoluteString == "https://download.developer.apple.com/Developer_Tools/X/X.xip")
    }

    @Test func usesTheUsualLinkWithoutTheList() async throws {
        let url = try await downloads { _, _ in
            (HTTPResponse(status: .unsupportedMediaType), nil)
        } perform: { try await $0.url(forXcode: "26.3") }
        #expect(url == AppleDownloads.usualURL(forXcode: "26.3"))
    }

    /// The way URLSession gives several cookies
    @Test func readsJoinedCookies() async throws {
        let cookies = "dslang=US-EN; Expires=Wed, 23 Dec 2026 18:00:00 GMT; Path=/, ADCDownloadAuth=a%2Bb=; Path=/"
        let cookie = try await downloads { _, _ in
            (HTTPResponse(status: .ok, headerFields: [.setCookie: cookies]), nil)
        } perform: { try await $0.cookies(for: AppleDownloads.usualURL(forXcode: "26.3")) }
        #expect(cookie == "dslang=US-EN; ADCDownloadAuth=a%2Bb=")
    }

    private func downloads<T>(
        answer: @escaping StandInClient.Answer,
        perform: (AppleDownloads) async throws -> T
    ) async throws -> T {
        try await withDependencies {
            $0.httpClient = StandInClient(answer: answer)
            $0.anisetteDataProvider = StandInAnisette()
        } operation: {
            try await perform(AppleDownloads(login: .init(adsid: "id", token: "token", expiry: .distantFuture)))
        }
    }
}

private struct StandInClient: HTTPClientProtocol, ClientTransport {
    typealias Answer = @Sendable (HTTPRequest, HTTPBody?) throws -> (HTTPResponse, HTTPBody?)

    var answer: Answer
    var asOpenAPITransport: ClientTransport { self }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        try answer(request, body)
    }

    func makeWebSocket(url: URL) async throws -> WebSocketSession { throw CancellationError() }

    func withEphemeralClient<T>(perform: (any HTTPClientProtocol) async throws -> T) async throws -> T {
        try await perform(self)
    }
}

private struct StandInAnisette: AnisetteDataProvider {
    func deviceInfo() async throws -> DeviceInfo {
        DeviceInfo(deviceID: "device", clientInfo: "client", akdUserAgent: "agent")
    }

    func fetchAnisetteData() async throws -> AnisetteData {
        AnisetteData(
            clientTime: .now, routingInfo: 1, machineID: "machine", localUserID: "user",
            oneTimePassword: "password", deviceInfo: try await deviceInfo()
        )
    }
}
