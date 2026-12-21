#if !os(Android)
import Foundation
import XKit

/// Finds `xtool-adi serve` on this Wi-Fi. It doesn't announce itself, so its port is tried on
/// every address of the network.
public enum AnisetteServerDiscovery {
    public static let port = 6969

    public static func find() async -> [URL] {
        let candidates = await LocalNetwork.scan(port: port)
            .compactMap { URL(string: "http://\($0):\(port)") }
        return await withTaskGroup(of: URL?.self) { group in
            for url in candidates {
                group.addTask {
                    // something else may use that port
                    (try? await AnisetteSource.checkServer(at: url)) != nil ? url : nil
                }
            }
            return await group.reduce(into: []) { found, url in
                if let url { found.append(url) }
            }
            .sorted { $0.absoluteString < $1.absoluteString }
        }
    }
}
#endif
