import Dependencies
import Foundation
import HTTPTypes
import XUtils

/// Apple's developer downloads (`download.developer.apple.com`, what
/// developer.apple.com/download/all links to), with the login that signs apps.
///
/// The site normally wants a web login (the `myacinfo` cookie, then `ADCDownloadAuth`), which is
/// a separate sign-in with its own 2FA; that's how xcodes does it. Here Xcode's own login token
/// (GrandSlam: what xtool signs apps with, from `xtool auth login`) is sent in its place, on the
/// same endpoints. Whether Apple accepts it is not verified yet: every step throws a clear
/// error when Apple refuses, so callers can fall back to the browser.
public struct AppleDownloads: Sendable {
    public struct Refused: Error, CustomStringConvertible {
        public var description: String
    }

    public struct Download: Decodable, Sendable {
        public var name: String
        public var dateModified: String?
        public var files: [File]?
        public struct File: Decodable, Sendable {
            public var filename: String?
            public var remotePath: String?
        }
    }

    private struct DownloadList: Decodable {
        var downloads: [Download]?
    }

    private let login: DeveloperServicesLoginToken
    /// Cookies Apple set on earlier responses (e.g. the session cookies `list` returns),
    /// sent back on later requests the way a browser would.
    private let cookies = CookieJar()
    private let log: @Sendable (String) -> Void

    public init(login: DeveloperServicesLoginToken, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.login = login
        self.log = log
    }

    private func request(_ method: HTTPRequest.Method, _ url: URL) async throws -> HTTPRequest {
        @Dependency(\.anisetteDataProvider) var anisetteProvider
        let anisette = try await anisetteProvider.fetchAnisetteData().forXcode
        var request = HTTPRequest(method: method, url: url)
        request.headerFields[.userAgent] = "Xcode"
        request.headerFields[.accept] = "application/json, text/plain, */*"
        request.headerFields[.init(DeviceInfo.xcodeVersionKey)!] = DeviceInfo.xcodeVersion
        request.headerFields[.init("X-Apple-App-Info")!] = "com.apple.gs.xcode.auth"
        request.headerFields[.init("X-Apple-I-Identity-Id")!] = login.adsid
        request.headerFields[.init("X-Apple-GS-Token")!] = login.token
        for (key, value) in anisette.dictionary {
            request.headerFields[.init(key)!] = value
        }
        if let cookie = cookies.header {
            request.headerFields[.cookie] = cookie
        }
        return request
    }

    private func send(_ request: HTTPRequest, body: Data? = nil) async throws -> (HTTPResponse, Data) {
        @Dependency(\.httpClient) var httpClient
        let (response, data) = try await httpClient.makeRequest(request, body: body, requireHTTPSuccess: false)
        cookies.store(response.headerFields[values: .setCookie])
        return (response, data)
    }

    /// Everything developer.apple.com/download/all lists (Xcode, Command Line Tools, Metal, ...).
    public func list() async throws -> [Download] {
        let url = URL(string: "https://developer.apple.com/services-account/QH65B2/downloadws/listDownloads.action")!
        // Without a body, not with an empty one: URLSession streams that with a content type of its
        // own, which Apple refuses with HTTP 415.
        let (response, body) = try await send(try await request(.post, url))
        guard response.status.kind == .successful,
              let downloads = (try? JSONDecoder().decode(DownloadList.self, from: body))?.downloads else {
            throw Refused(description: "Apple's download list refused the Apple ID login token (HTTP \(response.status.code))")
        }
        return downloads
    }

    /// The `Cookie` header for downloading a `https://download.developer.apple.com/...` file.
    public func cookies(for url: URL) async throws -> String {
        guard url.scheme == "https", url.host == "download.developer.apple.com" else {
            throw Refused(description: "not a download.developer.apple.com URL: \(url)")
        }
        let cookie = try await downloadCookie(forPath: url.path)
        return cookies.header ?? cookie
    }

    /// Where an Xcode release is, e.g. "26.3".
    public func url(forXcode version: String) async throws -> URL {
        let downloads: [Download]
        do {
            downloads = try await list()
        } catch let error as Refused {
            log("\(error); trying the usual link")
            return Self.usualURL(forXcode: version)
        }
        let path = downloads.first { $0.name == "Xcode \(version)" }?.files?
            .compactMap(\.remotePath).first { $0.hasSuffix(".xip") }
        return path.flatMap { URL(string: "https://download.developer.apple.com\($0)") }
            ?? Self.usualURL(forXcode: version)
    }

    /// Apple's direct link to an Xcode release, e.g. ".../Xcode_26.3/Xcode_26.3.xip".
    /// Betas and release candidates have other names.
    public static func usualURL(forXcode version: String) -> URL {
        URL(string: "https://download.developer.apple.com/Developer_Tools/Xcode_\(version)/Xcode_\(version).xip")!
    }

    /// The `ADCDownloadAuth` cookie for a file, e.g. `/Developer_Tools/Xcode_26.3/Xcode_26.3.xip`.
    ///
    /// Tries the endpoints that hand it out (Xcode's, then the web site's), each with the login
    /// token and the cookies Apple set so far; the error lists what each one answered.
    func downloadCookie(forPath path: String) async throws -> String {
        if let cookie = cookies.value(named: "ADCDownloadAuth") {
            return "ADCDownloadAuth=\(cookie)"
        }
        let endpoints = [
            "https://developerservices2.apple.com/services/download",
            "https://developer.apple.com/services-account/download",
            "https://developer.apple.com/devcenter/download.action",
        ]
        var answers: [String] = []
        for endpoint in endpoints {
            var components = URLComponents(string: endpoint)!
            components.queryItems = [URLQueryItem(name: "path", value: path)]
            let (response, body) = try await send(try await request(.get, components.url!))
            if let cookie = cookies.value(named: "ADCDownloadAuth") {
                log("Download access from \(components.host ?? "")\(components.path)")
                return "ADCDownloadAuth=\(cookie)"
            }
            let snippet = String(decoding: body.prefix(160), as: UTF8.self)
                .split(whereSeparator: \.isNewline).joined(separator: " ")
            answers.append("\(components.host ?? "")\(components.path): HTTP \(response.status.code)"
                + (snippet.isEmpty ? "" : " \(snippet)"))
        }
        let names = cookies.names.joined(separator: ", ")
        throw Refused(description: """
        Apple didn't give a download cookie for the Apple ID login token
        \(answers.map { "  " + $0 }.joined(separator: "\n"))
          cookies so far: \(names.isEmpty ? "none" : names)
        """)
    }
}

/// A minimal cookie store: name=value pairs from Set-Cookie headers, all sent back on every
/// request (they're only used with Apple's developer hosts).
private final class CookieJar: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(name: String, value: String)] = []

    func store(_ setCookies: [String]) {
        lock.withLock {
            // URLSession joins several Set-Cookie headers with commas. Dates have commas too, but
            // no `name=` after them.
            for header in setCookies.flatMap({ $0.split(separator: /,\s*(?=[^;,\s=]+=)/) }) {
                guard let pair = header.split(separator: ";").first,
                      let equals = pair.firstIndex(of: "=") else { continue }
                let name = pair[..<equals].trimmingCharacters(in: .whitespaces)
                let value = String(pair[pair.index(after: equals)...])
                values.removeAll { $0.name == name }
                if !value.isEmpty { values.append((name, value)) }
            }
        }
    }

    func value(named name: String) -> String? {
        lock.withLock { values.first { $0.name == name }?.value }
    }

    var names: [String] { lock.withLock { values.map(\.name) } }

    var header: String? {
        lock.withLock { values.isEmpty ? nil : values.map { "\($0.name)=\($0.value)" }.joined(separator: "; ") }
    }
}
