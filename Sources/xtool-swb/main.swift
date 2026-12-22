import Foundation
import XToolSwiftBuild
#if os(Android)
import CXKit
#endif

#if os(Android)
// Must run before any subprocess is spawned. See sigchld_shim.h.
_ = xtool_reset_sigchld()
#endif
await SwiftBuildHelper.main()
