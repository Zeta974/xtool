import Foundation

/// Generates the Swift classes Xcode writes for Core Data entities whose codegen is
/// "Class Definition" (`<Entity>+CoreDataClass.swift` and `<Entity>+CoreDataProperties.swift`)
/// or "Category/Extension" (only the properties file), like `momc --swift-codegen`.
///
/// The app's own code uses these classes, so without them it doesn't compile.
struct CoreDataCodegen: Sendable {
    var model: CoreDataModel
    /// The model's name: the `.xcdatamodeld` (or `.xcdatamodel`) without its extension.
    var modelName: String

    struct File: Sendable, Equatable {
        var name: String
        var contents: String
    }

    /// The generated files, in the order momc writes them.
    func files() -> [File] {
        var files: [File] = []
        for entity in model.entities.sorted(by: { $0.name < $1.name }) {
            guard let mode = entity.codeGenerationType, mode == "class" || mode == "category",
                  let className = Self.className(of: entity) else { continue }
            if mode == "class" {
                files.append(File(name: "\(className)+CoreDataClass.swift", contents: classFile(entity, className)))
            }
            files.append(File(name: "\(className)+CoreDataProperties.swift", contents: propertiesFile(entity, className)))
        }
        if !files.isEmpty {
            files.append(File(name: "\(modelName)+CoreDataModel.swift", contents: modelFile()))
        }
        return files
    }

    /// The Swift class name of an entity: `representedClassName` without a module prefix
    /// (`.Item`, `MyApp.Item`).
    static func className(of entity: CoreDataModel.Entity) -> String? {
        guard let name = entity.representedClassName, !name.isEmpty else { return nil }
        return name.split(separator: ".").last.map(String.init)
    }

    /// The "Created by" line names the user and the day, like Xcode's file templates.
    var author: String = ProcessInfo.processInfo.environment["USER"] ?? ""
    var date: Date = Date()

    private func header(_ fileName: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = String(format: "%02d", (parts.year ?? 2000) % 100)
        let day = "\(parts.month ?? 1)/\(parts.day ?? 1)/\(year)"
        return [
            "//",
            "//  \(fileName)",
            "//  ",
            "//",
            "//  Created by \(author) on \(day).",
            "//",
            "//  This file was automatically generated and should not be edited.",
            "//",
            "",
            "",
        ].joined(separator: "\n")
    }

    func modelFile() -> String {
        header("\(modelName)+CoreDataModel.swift") + imports + """

        public typealias \(modelName)FoundationFrameworkSet = NSSet
        public typealias \(modelName)CoreDataFrameworkManagedObject = NSManagedObject



        """
    }

    private var imports: String {
        "public import Foundation\npublic import CoreData\n"
    }

    private func superclass(of entity: CoreDataModel.Entity) -> String {
        guard let parentName = entity.parentEntity, let parent = model.entity(named: parentName),
              let className = Self.className(of: parent) else { return "NSManagedObject" }
        return className
    }

    func classFile(_ entity: CoreDataModel.Entity, _ className: String) -> String {
        header("\(className)+CoreDataClass.swift") + imports + """

        public typealias \(className)CoreDataClassSet = NSSet

        @objc(\(className))
        public class \(className): \(superclass(of: entity)) {

        }

        """
    }

    func propertiesFile(_ entity: CoreDataModel.Entity, _ className: String) -> String {
        var out = header("\(className)+CoreDataProperties.swift") + imports + """


        public typealias \(className)CoreDataPropertiesSet = NSSet

        extension \(className) {

            @nonobjc public class func fetchRequest() -> NSFetchRequest<\(className)> {
                return NSFetchRequest<\(className)>(entityName: "\(entity.name)")
            }


        """
        // Attributes, then relationships. Fetched properties get no declaration.
        let declared = entity.properties.filter { $0.kind == .attribute }
            + entity.properties.filter { $0.kind == .relationship }
        for property in declared {
            guard let type = swiftType(of: property) else { continue }
            out += "    @NSManaged public var \(property.name): \(type)\n"
        }
        out += "\n}\n"
        for property in entity.properties where property.kind == .relationship && property.isToMany {
            out += accessors(for: property, of: className)
        }
        // A subentity's class inherits the conformance from its parent's.
        if entity.parentEntity == nil {
            out += """

            extension \(className) : Identifiable {

            }

            """
        }
        return out
    }

    private func accessors(for relationship: CoreDataModel.Property, of className: String) -> String {
        let name = relationship.name
        let capitalized = name.prefix(1).uppercased() + name.dropFirst()
        let destination = relationship.destinationEntity
            .flatMap { model.entity(named: $0) }
            .flatMap(Self.className(of:)) ?? "NSManagedObject"
        var lines: [String] = []
        if relationship.isOrdered {
            lines += [
                "@objc(insertObject:in\(capitalized)AtIndex:)",
                "@NSManaged public func insertInto\(capitalized)(_ value: \(destination), at idx: Int)",
                "",
                "@objc(removeObjectFrom\(capitalized)AtIndex:)",
                "@NSManaged public func removeFrom\(capitalized)(at idx: Int)",
                "",
                "@objc(insert\(capitalized):atIndexes:)",
                "@NSManaged public func insertInto\(capitalized)(_ values: [\(destination)], at indexes: NSIndexSet)",
                "",
                "@objc(remove\(capitalized)AtIndexes:)",
                "@NSManaged public func removeFrom\(capitalized)(at indexes: NSIndexSet)",
                "",
                "@objc(replaceObjectIn\(capitalized)AtIndex:withObject:)",
                "@NSManaged public func replace\(capitalized)(at idx: Int, with value: \(destination))",
                "",
                "@objc(replace\(capitalized)AtIndexes:with\(capitalized):)",
                "@NSManaged public func replace\(capitalized)(at indexes: NSIndexSet, with values: [\(destination)])",
                "",
            ]
        }
        let collection = relationship.isOrdered ? "NSOrderedSet" : "NSSet"
        lines += [
            "@objc(add\(capitalized)Object:)",
            "@NSManaged public func addTo\(capitalized)(_ value: \(destination))",
            "",
            "@objc(remove\(capitalized)Object:)",
            "@NSManaged public func removeFrom\(capitalized)(_ value: \(destination))",
            "",
            "@objc(add\(capitalized):)",
            "@NSManaged public func addTo\(capitalized)(_ values: \(collection))",
            "",
            "@objc(remove\(capitalized):)",
            "@NSManaged public func removeFrom\(capitalized)(_ values: \(collection))",
            "",
        ]
        let body = lines.map { $0.isEmpty ? "" : "    \($0)" }.joined(separator: "\n")
        return "\n// MARK: Generated accessors for \(name)\nextension \(className) {\n\n\(body)\n}\n"
    }

    /// The Swift type Xcode declares for a property. Scalars (`usesScalarValueType`) are
    /// never optional; objects always are.
    func swiftType( // swiftlint:disable:this cyclomatic_complexity
        of property: CoreDataModel.Property
    ) -> String? {
        switch property.kind {
        case .relationship:
            if property.isToMany { return property.isOrdered ? "NSOrderedSet?" : "NSSet?" }
            let destination = property.destinationEntity
                .flatMap { model.entity(named: $0) }
                .flatMap(Self.className(of:)) ?? "NSManagedObject"
            return "\(destination)?"
        case .fetchedProperty:
            return "NSArray?"
        case .attribute:
            let scalar = property.usesScalarValueType ?? false
            switch property.attributeType ?? "Undefined" {
            case "Integer 16": return scalar ? "Int16" : "NSNumber?"
            case "Integer 32": return scalar ? "Int32" : "NSNumber?"
            case "Integer 64": return scalar ? "Int64" : "NSNumber?"
            case "Double": return scalar ? "Double" : "NSNumber?"
            case "Float": return scalar ? "Float" : "NSNumber?"
            case "Boolean": return scalar ? "Bool" : "NSNumber?"
            case "Decimal": return "NSDecimalNumber?"
            case "String": return "String?"
            case "Date": return "Date?"
            case "Binary": return "Data?"
            case "UUID": return "UUID?"
            case "URI": return "URL?"
            case "Transformable":
                let custom = property.attributes["customClassName"] ?? ""
                return custom.isEmpty ? "NSObject?" : "\(custom)?"
            case "ObjectID": return "NSManagedObjectID?"
            default: return "NSObject?"
            }
        }
    }
}
