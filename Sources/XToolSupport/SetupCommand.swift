import ArgumentParser
import Foundation
import XUtils
import Dependencies
import XKit
import PackLib
import XCLIUtils
import XWiFi

struct SetupCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "Set up xtool for iOS development",
        discussion: """
        Authenticates with Apple if needed, then adds the iOS SDK to SwiftPM. On Android, \
        then explains how to connect a device. Ends with `xtool doctor`'s report.

        Equivalent to running `xtool auth && xtool sdk && xtool doctor`
        """
    )

    func run() async throws {
        try await SetupOperation().run()
    }
}

struct SetupOperation {
    var quiet = false

    func run() async throws {
        try await AuthOperation(logoutFromExisting: false, quiet: quiet).run()
        try await EnsureSDKOperation(quiet: quiet).run()
        guard !quiet else { return }
        #if os(Android)
        if WiFiPairings.all().isEmpty, RemotePairings.all().isEmpty {
            d.out.print("""

            Connect your iPhone (needed once; then xtool reaches it over Wi-Fi by itself):
              1. Plug it into this device. If Android shows a USB notification, set
                 "USB controlled by" to "This device" (or use a USB OTG adapter).
              2. Run `xtool usb` and allow access in the Android dialog. Keep it running.
              3. In another Termux session: `xtool wifi pair`, and tap Trust on the iPhone.
            On iOS 27 or later you can do it without a cable: `xtool wifi pair --wireless`.
            """)
        }
        #endif
        d.out.print()
        await DoctorReport.make().print()
    }
}
