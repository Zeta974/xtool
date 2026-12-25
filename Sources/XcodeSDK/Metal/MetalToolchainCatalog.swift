import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Apple's list of Metal toolchains, which Xcode has as an extra download since Xcode 26.
///
/// Every Xcode compiles shaders with the toolchain that belongs to it. Nobody has to sign in for them.
public enum MetalToolchainCatalog {
    public struct Asset: Sendable, Equatable {
        /// Such as `17C7003j`
        public var build: String
        public var url: URL
        public var downloadSize: Int64
        /// The SHA-256 of the download
        public var checksum: Data
        /// Opens the download
        public var key: Data?
    }

    /// Says which toolchain belongs to which Xcode.
    public static let index = URL(
        string: "https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex"
    )!

    private static let type = "com.apple.MobileAsset.MetalToolchain"

    /// The builds of the toolchain that fit an Xcode, best first.
    ///
    /// - Parameters:
    ///   - xcodeBuild: Such as `17C529`
    ///   - index: What ``index`` leads to
    public static func builds(forXcode xcodeBuild: String, index: Data) throws -> [String] {
        struct Index: Decodable {
            struct Mapping: Decodable {
                var assetType: String?
                var assetBuildUpdate: String?
                var xcodeBuildUpdate: String?
            }

            var xcodeToOtherDownloadablesMappings: [Mapping]
        }
        let mappings = try PropertyListDecoder().decode(Index.self, from: index).xcodeToOtherDownloadablesMappings
        // Apple adds newer ones at the end.
        return mappings.reversed().compactMap {
            $0.assetType == "metalToolchain" && $0.xcodeBuildUpdate == xcodeBuild ? $0.assetBuildUpdate : nil
        }
    }

    /// Asks Apple where a toolchain is.
    public static func request(forBuild build: String) throws -> URLRequest {
        struct Query: Encodable {
            var assetAudience = "02d8e57e-dd1c-4090-aa50-b4ed2aef0062"
            var assetType = MetalToolchainCatalog.type
            var clientVersion = 2
            var requestedBuild: String

            enum CodingKeys: String, CodingKey {
                case assetAudience = "AssetAudience"
                case assetType = "AssetType"
                case clientVersion = "ClientVersion"
                case requestedBuild = "RequestedBuild"
            }
        }
        var request = URLRequest(url: URL(string: "https://gdmf.apple.com/v2/assets")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Query(requestedBuild: build))
        return request
    }

    /// Reads the answer, whose middle part has the assets. Returns nil if Apple doesn't have the build.
    public static func asset(build: String, answer: Data) throws -> Asset? {
        struct Answer: Decodable {
            struct Asset: Decodable {
                var build: String?
                var base: String
                var path: String
                var size: Int64
                var checksum: Data
                var key: Data?

                enum CodingKeys: String, CodingKey {
                    case build = "Build"
                    case base = "__BaseURL"
                    case path = "__RelativePath"
                    case size = "_DownloadSize"
                    case checksum = "_Measurement-SHA256"
                    case key = "ArchiveDecryptionKey"
                }
            }

            var assets: [Asset]

            enum CodingKeys: String, CodingKey { case assets = "Assets" }
        }
        let parts = String(decoding: answer, as: UTF8.self).split(separator: ".")
        guard parts.count == 3 else { throw unreadable }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let json = Data(base64Encoded: payload) else { throw unreadable }
        let assets = try JSONDecoder().decode(Answer.self, from: json).assets
        guard let asset = assets.first(where: { $0.build == build }) else { return nil }
        guard let url = URL(string: asset.base + asset.path), url.scheme == "https" else { throw unreadable }
        return Asset(
            build: build, url: url, downloadSize: asset.size, checksum: asset.checksum, key: asset.key
        )
    }

    private static var unreadable: XcodeArchive.InvalidError {
        XcodeArchive.InvalidError(description: "Apple's list of Metal toolchains can't be read.")
    }
}
