import Foundation
import Dependencies
import ArgumentParser
import XCLIUtils
import XKit
import PackLib
import XUtils
#if os(Android)
import NIOCore
import XWiFi
#endif

struct DoctorCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Check that xtool is set up, and that builds match Xcode's",
        discussion: """
        Lists what is installed and what is missing: Apple account, SDKs, device connection and \
        Metal toolchain. In a project folder, also checks that the SDK of the project's Xcode \
        is installed, since apps built with another SDK can look different from Xcode's builds. \
        Exits with an error if something needed is missing.
        """
    )

    func run() async throws {
        let report = await DoctorReport.make()
        report.print()
        if report.hasFailures {
            throw ExitCode.failure
        }
    }
}

struct DoctorReport {
    enum Status: String {
        case ok = "✓"
        case warning = "!"
        case missing = "✗"
        case info = "-"
    }

    struct Check {
        var status: Status
        var title: String
        var detail: String?
    }

    struct Section {
        var name: String
        var checks: [Check]
    }

    var sections: [Section] = []

    var hasFailures: Bool {
        sections.contains { $0.checks.contains { $0.status == .missing } }
    }

    func print() {
        for section in sections {
            d.out.print(section.name)
            for check in section.checks {
                d.out.print("  \(check.status.rawValue) \(check.title)")
                for line in check.detail?.split(separator: "\n", omittingEmptySubsequences: false) ?? [] {
                    d.out.print("      \(line)")
                }
            }
            d.out.print()
        }
        if hasFailures {
            d.out.print("Fix the ✗ lines above; `xtool setup` walks through all of them.")
        } else {
            d.out.print("Everything needed is set up.")
        }
    }

    static func make() async -> DoctorReport {
        var report = DoctorReport()
        report.sections.append(Section(name: "xtool", checks: [
            Check(status: .info, title: "xtool \(XTool.version)", detail: "Update with `xtool-update` on Android."),
        ]))
        report.sections.append(Section(name: "Apple account", checks: [accountCheck()]))
        report.sections.append(Section(name: "SDK", checks: await sdkChecks()))
        report.sections.append(Section(name: "Metal", checks: [await metalCheck()]))
        #if os(Android)
        report.sections.append(Section(name: "Device", checks: await deviceChecks()))
        report.sections.append(Section(name: "Mac link", checks: [macLinkCheck()]))
        #endif
        return report
    }

    /// What `xtool metal-toolchain status` reports: installed, and the compiler runs.
    static func metalCheck() async -> Check {
        let toolchain = MetalToolchain()
        guard toolchain.isInstalled else {
            return Check(
                status: .info, title: "Metal toolchain not installed (only needed for .metal shaders)",
                detail: "Install it with `xtool metal-toolchain install` (downloads it with your Apple ID)."
            )
        }
        do {
            let version = try await toolchain.version()
            let number = version.firstMatch(of: /version ([0-9.]+)/).map { String($0.1) } ?? version
            return Check(status: .ok, title: "Metal toolchain \(number)")
        } catch {
            return Check(
                status: .missing, title: "Metal toolchain installed but doesn't run",
                detail: "\(error)\nReinstall it: `xtool metal-toolchain uninstall`, then `xtool metal-toolchain install`."
            )
        }
    }

    static func accountCheck() -> Check {
        switch try? AuthToken.saved() {
        case .xcode(let token)?:
            return Check(status: .ok, title: "Logged in, signing with team \(token.teamID)")
        case .some:
            return Check(status: .ok, title: "Logged in with an App Store Connect API key")
        case nil:
            return Check(status: .missing, title: "Not logged in", detail: "Run `xtool auth login`.")
        }
    }

    static func sdkChecks() async -> [Check] {
        #if os(macOS)
        return [Check(status: .ok, title: "Xcode's own SDK is used on macOS")]
        #else
        let sdks = (try? DarwinSDK.installed()) ?? []
        var checks: [Check] = sdks.map { sdk in
            let active = sdk.isActive ? " (default)" : ""
            if sdk.isActive || sdk.isUpToDate() {
                return Check(status: .ok, title: "\(sdk.displayName)\(active)", detail: sdk.bundle.path)
            }
            return Check(
                status: .warning, title: "\(sdk.displayName)\(active): built by an older xtool",
                detail: "Install it again to use it: `xtool sdk install <Xcode.xip or .app>`."
            )
        }
        if sdks.isEmpty {
            checks.append(Check(
                status: .missing, title: "No SDK installed",
                detail: "Run `xtool sdk get <Xcode version>`, or `xtool sdk install <Xcode.xip>`."
            ))
        }

        // The project in the current directory, if any.
        guard let (request, source) = await PackOperation.projectSDKRequest() else { return checks }
        let wanted = request.sdkVersion
        let xcode = request.xcodeVersion.map { "Xcode \($0), " } ?? ""
        if sdks.contains(where: { $0.iOSVersion == wanted && ($0.isActive || $0.isUpToDate()) }) {
            checks.append(Check(
                status: .ok, title: "This project uses \(xcode)iOS SDK \(wanted) (from \(source)): installed"
            ))
        } else {
            checks.append(Check(
                status: .warning,
                title: "This project uses \(xcode)iOS SDK \(wanted) (from \(source)): not installed",
                detail: """
                Builds use another SDK and only record \(wanted) in the app, so they may not match \
                Xcode's exactly. Install it: `xtool sdk get \(request.xcodeVersion ?? "<Xcode version>")`.
                """
            ))
        }
        return checks
        #endif
    }

    #if os(Android)
    static func deviceChecks() async -> [Check] {
        var checks: [Check] = []
        let prefix = ProcessInfo.processInfo.environment["PREFIX"] ?? "/data/data/com.termux/files/usr"
        func installed(_ path: String) -> Bool { FileManager.default.isExecutableFile(atPath: path) }

        if let path = WiFiServeCommand.defaultSocketPath,
           let socket = try? SocketAddress(unixDomainSocketPath: path),
           FileManager.default.fileExists(atPath: path),
           await WiFiServeCommand.isReachable(socket) {
            checks.append(Check(status: .ok, title: "Device connection running (xtool usb or xtool wifi serve)"))
        }

        let pairings = Dictionary(
            RemotePairings.all().map { ($0.udid, $0.lastAddress) } + WiFiPairings.all().map { ($0.udid, $0.lastAddress) },
            uniquingKeysWith: { first, _ in first }
        ).sorted { $0.key < $1.key }
        if pairings.isEmpty {
            checks.append(Check(
                status: .missing, title: "No Wi-Fi pairing",
                detail: """
                Plug the iPhone in, run `xtool usb`, then `xtool wifi pair` in another session. \
                On iOS 27 or later, `xtool wifi pair --wireless` does it without a cable.
                """
            ))
        } else {
            let names = pairings.map { "\($0.key)\($0.value.map { " (last seen at \($0))" } ?? "")" }
            checks.append(Check(
                status: .ok, title: "Wi-Fi pairing for \(pairings.count) device(s); xtool connects by itself",
                detail: names.joined(separator: "\n")
            ))
        }

        if installed("\(prefix)/bin/xtool-usbmuxd") && installed("\(prefix)/bin/termux-usb") {
            checks.append(Check(status: .ok, title: "USB without root (xtool usb)"))
        } else {
            checks.append(Check(
                status: .warning, title: "USB without root not available",
                detail: "Needs `pkg install termux-api`, the Termux:API app, and xtool-usbmuxd (`xtool-update`)."
            ))
        }

        if (try? IDeviceLibrary.shared()) != nil {
            checks.append(Check(status: .ok, title: "iOS 17+ support (CoreDevice library)"))
        } else {
            checks.append(Check(
                status: .warning, title: "CoreDevice library missing: launching apps on iOS 17+ won't work",
                detail: "Reinstall with `xtool-update`."
            ))
        }
        return checks
    }

    /// `xtool link` adds the Mac's key (comment `xtool-mac@…`) and starts sshd.
    static func macLinkCheck() -> Check {
        let keys = FileManager.default.xtoolHomeDirectory.appendingPathComponent(".ssh/authorized_keys")
        let linked = ((try? String(contentsOf: keys, encoding: .utf8)) ?? "").contains(" xtool-mac@")
        guard linked else {
            return Check(
                status: .info, title: "No Mac linked (optional: sends SDKs and compares with Xcode)",
                detail: "On the Mac run `xtool-mac link`, then the `xtool link …` command it prints, here."
            )
        }
        return Check(status: .ok, title: "Mac linked (xtool-mac); sshd starts with Termux")
    }

    #endif
}
