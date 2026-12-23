import Foundation

/// Compiles an iOS XIB to a `.nib` the way Xcode 26's `ibtool` does.
struct XIBCompiler {
    let document: InterfaceDocument

    init(contentsOf url: URL, module: String? = nil) throws {
        document = try InterfaceDocument(contentsOf: url, module: module)
        guard document.kind == .xib else { throw StoryboardError.invalid("not a XIB") }
    }

    func compile() throws -> Data {
        let nib = InterfaceNib(document: document)
        let objects = document.element.child("objects")?.children ?? []
        for object in objects {
            switch (object.name, object.attributes["placeholderIdentifier"]) {
            case ("placeholder", "IBFilesOwner"): nib.ownerID = object.attributes["id"]
            case ("placeholder", "IBFirstResponder"): nib.firstResponderID = object.attributes["id"]
            case ("placeholder", _): throw StoryboardError.unsupported("placeholders for objects of the app")
            default: try nib.add(topLevel: object)
            }
        }
        try nib.resolveConstraints()
        let connections = try InterfaceConnections(in: objects)
        guard connections.segues.isEmpty else { throw StoryboardError.invalid("segues in a XIB") }
        for connection in connections.connections { try nib.connect(connection) }
        return try nib.archive().encode()
    }

    /// Compiles `source` (`<Name>.xib`) into `<Name>.nib` inside `directory`.
    @discardableResult
    static func compileXIB(at source: URL, into directory: URL, module: String? = nil) throws -> URL {
        let data = try XIBCompiler(contentsOf: source, module: module).compile()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".nib")
        try data.write(to: output)
        return output
    }
}
