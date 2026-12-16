import Foundation
import XcodeProjects
import XUtils

// MARK: - Info.plist and entitlements

extension XcodeProjectPlanner {

    // swiftlint:disable:next cyclomatic_complexity
    func infoPlist(for module: Module) throws -> [String: any Sendable] {
        let settings = module.settings
        var plist: [String: any Sendable] = [:]

        if settings["GENERATE_INFOPLIST_FILE"] == "YES" {
            for (key, value) in settings where key.hasPrefix("INFOPLIST_KEY_") {
                var name = String(key.dropFirst("INFOPLIST_KEY_".count))
                if name.hasSuffix("_Generation") {
                    guard value == "YES" else { continue }
                    switch name.dropLast("_Generation".count) {
                    case "UILaunchScreen":
                        // Xcode writes the generated launch screen nested in itself.
                        plist["UILaunchScreen"] = ["UILaunchScreen": [String: any Sendable]()]
                    case "UIApplicationSceneManifest":
                        plist["UIApplicationSceneManifest"] = ["UIApplicationSupportsMultipleScenes": true]
                    case "UIApplicationSupportsIndirectInputEvents":
                        plist["UIApplicationSupportsIndirectInputEvents"] = true
                    default:
                        break
                    }
                    continue
                }
                for (suffix, replacement) in [("_iPad", "~ipad"), ("_iPhone", "~iphone")] where name.hasSuffix(suffix) {
                    name = String(name.dropLast(suffix.count)) + replacement
                }
                if name.hasPrefix("UISupportedInterfaceOrientations") || name == "UIRequiredDeviceCapabilities" {
                    plist[name] = Self.words(value)
                } else if value == "YES" || value == "NO" {
                    plist[name] = value == "YES"
                } else {
                    plist[name] = value
                }
            }
            if let version = settings["MARKETING_VERSION"] { plist["CFBundleShortVersionString"] = version }
            if let build = settings["CURRENT_PROJECT_VERSION"] { plist["CFBundleVersion"] = build }
        }

        if let file = module.path("INFOPLIST_FILE") {
            // XcodeGen writes this file from the spec; it may not exist until then.
            if FileManager.default.fileExists(atPath: file.path) && module.target.infoPlist == nil {
                let data = try Data(contentsOf: file)
                guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: any Sendable] else {
                    throw StringError("\(file.path) has an invalid format: expected a dictionary.")
                }
                plist.merge(contents, uniquingKeysWith: { $1 })
            } else if module.target.infoPlist == nil {
                warn("Info.plist \(file.path) of '\(module.target.name)' doesn't exist.")
            }
        }
        if let inline = module.target.infoPlist {
            plist.merge(inline, uniquingKeysWith: { $1 })
        }

        plist = InfoPlistVariables.expand(plist, settings: settings)

        plist["CFBundleIdentifier"] = module.bundleID
        plist["CFBundleExecutable"] = module.name
        if plist["CFBundleName"] == nil, let productName = settings["PRODUCT_NAME"] {
            plist["CFBundleName"] = productName
        }
        if plist["CFBundleDisplayName"] == nil {
            plist["CFBundleDisplayName"] = plist["CFBundleName"] ?? module.name
        }
        if plist["CFBundleDevelopmentRegion"] == nil, let language = settings["DEVELOPMENT_LANGUAGE"] {
            plist["CFBundleDevelopmentRegion"] = language
        }
        let isBundle = module.target.kind == .application || module.target.kind == .appExtension
        if isBundle && plist["UIDeviceFamily"] == nil {
            let families = (settings["TARGETED_DEVICE_FAMILY"] ?? "1,2")
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if !families.isEmpty { plist["UIDeviceFamily"] = families }
        }

        // xtool compiles a subset of storyboards (launch screens built from views, colors and
        // constraints). A launch screen storyboard that isn't there would show a black screen,
        // so for the others fall back to a plain launch screen.
        for key in ["UILaunchStoryboardName", "UIMainStoryboardFile", "UILaunchStoryboardName~ipad",
                    "UIMainStoryboardFile~ipad", "UILaunchStoryboardName~iphone", "UIMainStoryboardFile~iphone"] {
            guard let name = plist[key] as? String else { continue }
            if !name.isEmpty {
                let storyboards = module.target.resources.map(\.source).filter { $0.lastPathComponent == "\(name).storyboard" }
                guard storyboards.isEmpty else {
                    let problems = storyboards.compactMap(storyboardProblem)
                    if problems.isEmpty { continue }
                    warn("""
                    '\(module.target.name)' uses the storyboard '\(name)' (\(key)), which xtool can't compile yet \
                    (\(problems[0])); removing it.
                    """)
                    plist[key] = nil
                    if key.hasPrefix("UILaunchStoryboardName") && plist["UILaunchScreen"] == nil {
                        plist["UILaunchScreen"] = [String: any Sendable]()
                    }
                    continue
                }
                warn("'\(module.target.name)' uses the storyboard '\(name)' (\(key)), which isn't in its resources; removing it.")
            }
            plist[key] = nil
            if key.hasPrefix("UILaunchStoryboardName") && plist["UILaunchScreen"] == nil {
                plist["UILaunchScreen"] = [String: any Sendable]()
            }
        }
        return plist
    }

    func writeInfoPlist(for module: Module) throws -> String {
        let url = supportDirectory.appendingPathComponent("\(module.name)-Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: infoPlist(for: module), format: .xml, options: 0)
        try data.write(to: url)
        return url.path
    }

    func writeEntitlements(for module: Module) throws -> String? {
        var entitlements: [String: any Sendable]
        if let inline = module.target.entitlements {
            entitlements = inline
        } else if let file = module.path("CODE_SIGN_ENTITLEMENTS") {
            guard FileManager.default.fileExists(atPath: file.path) else {
                warn("Entitlements file \(file.path) of '\(module.target.name)' doesn't exist; signing without it.")
                return nil
            }
            let data = try Data(contentsOf: file)
            guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: any Sendable] else {
                throw StringError("\(file.path) has an invalid format: expected a dictionary.")
            }
            entitlements = contents
        } else {
            return nil
        }
        entitlements = InfoPlistVariables.expand(entitlements, settings: module.settings)
        let url = supportDirectory.appendingPathComponent("\(module.name).entitlements")
        let data = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
        try data.write(to: url)
        return url.path
    }
}
