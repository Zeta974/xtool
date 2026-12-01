import Foundation
import Testing
import XKit
@testable import XToolSupport
@testable import XcodeProjects

private let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

@Test func findsTeamsByIDOrName() throws {
    let json = """
    [
      {"teamId": "AAAA111111", "status": "active", "name": "Jane Doe (Personal Team)", "memberships": []},
      {"teamId": "BBBB222222", "status": "active", "name": "Acme Inc",
       "memberships": [{"name": "Apple Developer Program", "platform": "ios"}]},
      {"teamId": "CCCC333333", "status": "active", "name": "Acme Labs", "memberships": []}
    ]
    """
    let teams = try JSONDecoder().decode([DeveloperServicesTeam].self, from: Data(json.utf8))

    #expect(try SigningTeam.find("bbbb222222", in: teams).name == "Acme Inc")
    #expect(try SigningTeam.find("acme labs", in: teams).id.rawValue == "CCCC333333")
    #expect(try SigningTeam.find("personal", in: teams).id.rawValue == "AAAA111111")
    #expect(throws: (any Error).self) { try SigningTeam.find("Acme", in: teams) }
    #expect(throws: (any Error).self) { try SigningTeam.find("Globex", in: teams) }
    #expect(SigningTeam.describe(teams[1]) == "Acme Inc (BBBB222222, paid)")
    #expect(SigningTeam.describe(teams[0]) == "Jane Doe (Personal Team) (AAAA111111, free)")
}

@Test func knowsWhichCapabilitiesNeedAPaidTeam() throws {
    func isFree(_ name: String) throws -> Bool {
        try #require(EntitlementCatalog.capability(named: name)).isFree
    }
    #expect(try isFree("app-groups"))
    #expect(try isFree("healthkit"))
    #expect(try !isFree("push-notifications"))
    #expect(try !isFree("sign-in-with-apple"))
    #expect(try !isFree("associated-domains"))
    #expect(try !isFree("siri"))

    let dropped = try EntitlementCatalog.keysDroppedForFreeTeam([
        "aps-environment": "development",
        "com.apple.security.application-groups": ["group.com.example"],
        "com.apple.developer.associated-domains": ["applinks:example.com"],
        "get-task-allow": true,
    ])
    #expect(dropped == ["aps-environment", "com.apple.developer.associated-domains"])
}

@Test func setsABuildSettingWithoutRewritingTheProject() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-editor-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("XcodeApp"), to: directory.appendingPathComponent("App"))
    let project = directory.appendingPathComponent("App/Demo.xcodeproj")
    let pbxproj = project.appendingPathComponent("project.pbxproj")
    let before = try String(contentsOf: pbxproj, encoding: .utf8)

    try XcodeProjectEditor.setBuildSetting(
        "CODE_SIGN_ENTITLEMENTS", to: "Widget/Widget.entitlements", target: "Widget", in: project
    )
    let after = try String(contentsOf: pbxproj, encoding: .utf8)
    let line = "\t\t\t\tCODE_SIGN_ENTITLEMENTS = Widget/Widget.entitlements;\n"
    #expect(after.components(separatedBy: line).count == 3)
    #expect(after.replacingOccurrences(of: line, with: "") == before)
    // Sorted among the other settings, as Xcode writes them.
    #expect(after.contains("buildSettings = {\n\(line)\t\t\t\tINFOPLIST_FILE = Widget/Info.plist;"))
    #expect(try XcodeProjectEditor.insert(
        "ZZZ", value: "1", intoConfiguration: "AA0000000000000000000038", of: after
    ).contains("SWIFT_VERSION = 6.0;\n\t\t\t\tZZZ = 1;\n\t\t\t};"))

    let graph = try XcodeBuildGraph(contentsOf: project, configuration: "Release")
    #expect(graph.target(named: "Widget")?.settings["CODE_SIGN_ENTITLEMENTS"] == "Widget/Widget.entitlements")
    #expect(graph.target(named: "Demo")?.settings["CODE_SIGN_ENTITLEMENTS"] == nil)
    #expect(graph.target(named: "Widget")?.projectURL?.lastPathComponent == "Demo.xcodeproj")

    // Running it again leaves the project alone.
    try XcodeProjectEditor.setBuildSetting(
        "CODE_SIGN_ENTITLEMENTS", to: "Other.entitlements", target: "Widget", in: project
    )
    #expect(try String(contentsOf: pbxproj, encoding: .utf8) == after)
    #expect(XcodeProjectEditor.quoted("$(SRCROOT)/A B.entitlements") == "\"$(SRCROOT)/A B.entitlements\"")
}
