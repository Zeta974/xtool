import Foundation
import XKit
import XToolSupport
import Dependencies
#if os(Android)
import CXKit
#endif

@_documentation(visibility: private)
@main
enum XToolMain {
    static func main() async throws {
        #if os(Android)
        // Must run before any subprocess is spawned. See sigchld_shim.h.
        let sigchld = xtool_reset_sigchld()
        if ProcessInfo.processInfo.environment["XTL_DEBUG_SIGCHLD"] != nil {
            FileHandle.standardError.write(Data("xtool: reset SIGCHLD disposition (was \(sigchld))\n".utf8))
        }
        #endif
        prepareDependencies {
            $0.devicePairingFile = pairingFile(udid:)
            // TODO: Improve persistence mechanism
            // for Windows, we could use dpapi.h or wincred.h.
            // for Linux, maybe use libsecret?
            // see https://github.com/atom/node-keytar
        }
        try await XTool.run()
    }
}
