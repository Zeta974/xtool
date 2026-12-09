#if os(Android)
import Android
import Foundation
import ArgumentParser
import XCLIUtils

/// `xtool usb`: the `xtool-usb` launcher under the xtool command, so the whole setup is
/// `xtool …` commands. The launcher stays a script: termux-usb calls it back with the fd.
struct USBCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "usb",
        abstract: "Connect to an iPhone plugged into this Android device, without root",
        discussion: """
        Asks Android for access to the iPhone (through the Termux:API app), then serves it to \
        xtool until you stop it with Ctrl-C. Use xtool in another Termux session meanwhile. \
        Needed once to pair for Wi-Fi (`xtool wifi pair`); after that xtool uses Wi-Fi by itself.
        """
    )

    @Argument(
        parsing: .allUnrecognized,
        help: "A /dev/bus/usb/BBB/DDD device path and usbmuxd options (e.g. -v), passed to xtool-usb"
    )
    var arguments: [String] = []

    func run() async throws {
        let launcher = "xtool-usb"
        var argv: [UnsafeMutablePointer<CChar>?] = ([launcher] + arguments).map { strdup($0) }
        argv.append(nil)
        execvp(launcher, &argv)
        // Only returns on failure.
        throw Console.Error("Could not run \(launcher) (\(String(cString: strerror(errno)))). Reinstall with `xtool-update`.")
    }
}
#endif
