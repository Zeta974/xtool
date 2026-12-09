#if os(Android)
import Android
import Foundation
import ArgumentParser
import XCLIUtils

/// Runs one of the Termux scripts installed next to xtool (`xtool-usb`, `xtool-link`) in
/// place of this process, so the whole setup is `xtool …` commands.
private func execLauncher(_ launcher: String, _ arguments: [String]) throws -> Never {
    var argv: [UnsafeMutablePointer<CChar>?] = ([launcher] + arguments).map { strdup($0) }
    argv.append(nil)
    execvp(launcher, &argv)
    // Only returns on failure.
    throw Console.Error("Could not run \(launcher) (\(String(cString: strerror(errno)))). Reinstall with `xtool-update`.")
}

/// `xtool usb`: the `xtool-usb` launcher. It stays a script: termux-usb calls it back with the fd.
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
        try execLauncher("xtool-usb", arguments)
    }
}

/// `xtool link`: lets a Mac (`xtool-mac`) reach this phone over SSH (see Android/xtool-link).
struct LinkCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "link",
        abstract: "Let a Mac send SDKs and files and run xtool here (with xtool-mac)",
        discussion: """
        On the Mac, run `xtool-mac link`: it prints the `xtool link <address>` command to run \
        here. Sets up SSH with the Mac's key (no password) and starts sshd with Termux.
        """
    )

    @Argument(
        parsing: .allUnrecognized,
        help: "The address xtool-mac link printed, or --status"
    )
    var arguments: [String] = []

    func run() async throws {
        try execLauncher("xtool-link", arguments)
    }
}
#endif
