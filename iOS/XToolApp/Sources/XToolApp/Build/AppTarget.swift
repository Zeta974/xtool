import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An app that an Xcode project can build.
struct AppTarget: Hashable, Sendable {
    var name: String
    /// The target's ID in its project
    var id: String
    /// The `.xcodeproj`
    var project: URL
    /// False if it's certainly for another device, such as a Mac or an Apple Watch
    var isForIPhone: Bool

    /// The apps in an `.xcodeproj` or `.xcworkspace`, those for the iPhone if there are any.
    ///
    /// Empty for anything else, such as an XcodeGen spec.
    static func find(in container: URL) -> [AppTarget] {
        let projects = switch container.pathExtension {
        case "xcodeproj": [container]
        case "xcworkspace": WorkspaceReader.projects(in: container)
        default: [URL]()
        }
        let apps = projects.flatMap(apps(in:))
        let forIPhone = apps.filter(\.isForIPhone)
        return forIPhone.isEmpty ? apps : forIPhone
    }

    /// The `.xcodeproj` that XcodeGen made last, next to its spec
    static func generatedProject(for spec: URL) -> URL? {
        let folder = spec.deletingLastPathComponent()
        func date(_ project: URL) -> Date {
            let file = project.appendingPathComponent("project.pbxproj").path
            let attributes = try? FileManager.default.attributesOfItem(atPath: file)
            return attributes?[.modificationDate] as? Date ?? .distantPast
        }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".xcodeproj") }
            .map { folder.appendingPathComponent($0, isDirectory: true) }
            .max { date($0) < date($1) }
    }

    private static func apps(in project: URL) -> [AppTarget] {
        guard let data = try? Data(contentsOf: project.appendingPathComponent("project.pbxproj")),
              let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let objects = file["objects"] as? [String: [String: Any]],
              let root = (file["rootObject"] as? String).flatMap({ objects[$0] })
        else { return [] }

        /// Values of a setting in all configurations
        func values(_ setting: String, of object: [String: Any]) -> [String] {
            let list = (object["buildConfigurationList"] as? String).flatMap { objects[$0] }
            return (list?["buildConfigurations"] as? [String] ?? []).compactMap {
                (objects[$0]?["buildSettings"] as? [String: Any])?[setting] as? String
            }
        }
        return (root["targets"] as? [String] ?? []).compactMap { id in
            guard let target = objects[id], let name = target["name"] as? String,
                  target["productType"] as? String == "com.apple.product-type.application" else { return nil }
            func setting(_ name: String) -> String? {
                values(name, of: target).first ?? values(name, of: root).first
            }
            return AppTarget(
                name: name, id: id, project: project,
                isForIPhone: isForIPhone(sdk: setting("SDKROOT"), platforms: setting("SUPPORTED_PLATFORMS"))
            )
        }
    }

    private static func isForIPhone(sdk: String?, platforms: String?) -> Bool {
        // These can be in an .xcconfig instead, or refer to other settings.
        if let platforms, !platforms.contains("$") { return platforms.contains("iphoneos") }
        return !["macosx", "watchos", "appletvos", "xros"].contains { sdk?.hasPrefix($0) == true }
    }

    // MARK: - Scheme

    /// Writes a scheme that builds only this app and what it needs, and returns its name.
    ///
    /// The build engine chooses between apps by scheme, and not every project shares one.
    func writeScheme() throws -> String {
        let scheme = "xtool-\(id)"
        let folder = project.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Self.escaped(name)
        let reference = """
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="\(Self.escaped(id))" \
        BuildableName="\(name).app" BlueprintName="\(name)" \
        ReferencedContainer="container:\(Self.escaped(project.lastPathComponent))"/>
        """
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme version="1.7">
          <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
            <BuildActionEntries>
              <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" \
        buildForArchiving="YES" buildForAnalyzing="YES">
                \(reference)
              </BuildActionEntry>
            </BuildActionEntries>
          </BuildAction>
          <LaunchAction buildConfiguration="Debug">
            <BuildableProductRunnable runnableDebuggingMode="0">
              \(reference)
            </BuildableProductRunnable>
          </LaunchAction>
        </Scheme>

        """
        try Data(text.utf8).write(to: folder.appendingPathComponent("\(scheme).xcscheme"))
        return scheme
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing("\"", with: "&quot;")
    }
}

/// Reads which projects are in a workspace.
private final class WorkspaceReader: NSObject, XMLParserDelegate {
    private var projects: [URL] = []
    /// The folders of the groups around the current element
    private var folders: [URL]
    private let base: URL

    private init(base: URL) {
        self.base = base
        folders = [base]
    }

    static func projects(in workspace: URL) -> [URL] {
        guard let data = try? Data(contentsOf: workspace.appendingPathComponent("contents.xcworkspacedata")) else {
            return []
        }
        let reader = WorkspaceReader(base: workspace.deletingLastPathComponent())
        let parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        return reader.projects
    }

    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        guard ["Group", "FileRef"].contains(element) else { return }
        // For example "group:App/App.xcodeproj"
        let location = (attributes["location"] ?? "").split(separator: ":", maxSplits: 1).map(String.init)
        let path = location.count == 2 ? location[1] : ""
        let folder = location.first == "container" ? base : folders.last ?? base
        let url = path.isEmpty ? folder : folder.appendingPathComponent(path)
        if element == "Group" {
            folders.append(url)
        } else if url.pathExtension == "xcodeproj" {
            projects.append(url.standardizedFileURL)
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?
    ) {
        if element == "Group" { folders.removeLast() }
    }
}
