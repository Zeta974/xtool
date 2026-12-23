import Foundation
private import XcodeProj

extension XCSchema.Project {
    public func pbxprojRepresentation(name: String, projectDirPath: String = "") throws -> Data {
        let xcprojData = try self.jsonRepresentation()
        let pbxproj = try PBXProj(xcprojData: xcprojData, projectName: name)
        try pbxproj.rootProject()?.projectDirPath = projectDirPath
        // dataRepresentation should never return nil
        return try pbxproj.dataRepresentation() ?? Data()
    }

    public init(pbxprojRepresentation data: Data) throws {
        let pbxproj = try PBXProj(data: data)
        pbxproj.dropDefaultHeaderRoles()
        let xcprojData = try pbxproj.xcprojData()
        try self.init(jsonRepresentation: xcprojData)
    }
}

extension PBXProj {
    /// CocoaPods marks project headers `ATTRIBUTES = (Project, )`. Project is the role of a
    /// header without attributes, and XcodeProj refuses the explicit form.
    func dropDefaultHeaderRoles() {
        for file in buildFiles {
            guard let attributes = file.settings?["ATTRIBUTES"]?.arrayValue, attributes.contains("Project") else {
                continue
            }
            file.settings?["ATTRIBUTES"] = .array(attributes.filter { $0 != "Project" })
        }
    }
}
