import Foundation

/// A stand-in for macOS's `/usr/libexec/PlistBuddy`, which build scripts use to read and edit
/// property lists (e.g. `PlistBuddy -c "Set :CFBundleVersion 42" "$INFOPLIST_FILE"`).
///
/// It runs the `-c` commands non-interactively, like PlistBuddy does, and saves the file in
/// its original format when a command changed it.
public struct PlistBuddy {
    public var output: (String) -> Void
    public var errorOutput: (String) -> Void

    public init(
        output: @escaping (String) -> Void = { FileHandle.standardOutput.write(Data($0.utf8)) },
        errorOutput: @escaping (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }
    ) {
        self.output = output
        self.errorOutput = errorOutput
    }

    struct Failure: Error {
        var message: String
    }

    private enum Container {
        case dictionary([String: Any])
        case array([Any])
    }

    /// Runs PlistBuddy's command line and returns its exit status.
    public func run(arguments: [String]) -> Int32 { // swiftlint:disable:this cyclomatic_complexity function_body_length
        var commands: [String] = []
        var xmlOutput = false
        var file: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-c":
                guard index + 1 < arguments.count else {
                    errorOutput("PlistBuddy: -c needs a command\n")
                    return 1
                }
                commands.append(arguments[index + 1])
                index += 1
            case "-x":
                xmlOutput = true
            case "-h":
                output(Self.usage)
                return 0
            default:
                if file == nil {
                    file = argument
                } else {
                    errorOutput("PlistBuddy: unexpected argument \(argument)\n")
                    return 1
                }
            }
            index += 1
        }
        guard let file else {
            output(Self.usage)
            return 1
        }
        guard !commands.isEmpty else {
            errorOutput("PlistBuddy: interactive mode isn't supported here; pass commands with -c.\n")
            return 1
        }

        let url = URL(fileURLWithPath: file)
        var format = PropertyListSerialization.PropertyListFormat.xml
        var root: Any = [String: Any]()
        if let data = try? Data(contentsOf: url) {
            do {
                root = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
            } catch {
                errorOutput("Error Reading File: \(file)\n")
                return 1
            }
        } else {
            output("File Doesn't Exist, Will Create: \(file)\n")
        }

        var status: Int32 = 0
        var modified = false
        commandLoop: for command in commands {
            let words = Self.words(command)
            guard let name = words.first else { continue }
            do {
                switch name.lowercased() {
                case "print":
                    let value = try words.count > 1 ? Self.value(at: Self.path(words[1]), in: root, command: "Print") : root
                    output(try xmlOutput ? Self.xml(value) : Self.describe(value) + "\n")
                case "set":
                    guard words.count >= 2 else { throw Failure(message: "Set: Invalid Arguments") }
                    let path = Self.path(words[1])
                    let existing = try Self.value(at: path, in: root, command: "Set")
                    let text = words.dropFirst(2).joined(separator: " ")
                    root = try Self.setting(try Self.convert(text, like: existing), at: path, in: root)
                    modified = true
                case "add":
                    guard words.count >= 3 else { throw Failure(message: "Add: Invalid Arguments") }
                    let path = Self.path(words[1])
                    let new = try Self.make(type: words[2], text: words.dropFirst(3).joined(separator: " "))
                    root = try Self.adding(new, at: path, in: root, entry: words[1])
                    modified = true
                case "delete":
                    guard words.count >= 2 else { throw Failure(message: "Delete: Invalid Arguments") }
                    root = try Self.deleting(at: Self.path(words[1]), in: root, entry: words[1])
                    modified = true
                case "copy":
                    guard words.count >= 3 else { throw Failure(message: "Copy: Invalid Arguments") }
                    let value = try Self.value(at: Self.path(words[1]), in: root, command: "Copy")
                    root = try Self.adding(value, at: Self.path(words[2]), in: root, entry: words[2])
                    modified = true
                case "clear":
                    root = try Self.make(type: words.count > 1 ? words[1] : "dict", text: "")
                    modified = true
                case "merge":
                    guard words.count >= 2 else { throw Failure(message: "Merge: Invalid Arguments") }
                    root = try merging(file: words[1], into: root, at: words.count > 2 ? Self.path(words[2]) : [])
                    modified = true
                case "import":
                    guard words.count >= 3 else { throw Failure(message: "Import: Invalid Arguments") }
                    let data = try Data(contentsOf: URL(fileURLWithPath: words[2]))
                    let path = Self.path(words[1])
                    if (try? Self.value(at: path, in: root, command: "Import")) != nil {
                        root = try Self.setting(data, at: path, in: root)
                    } else {
                        root = try Self.adding(data, at: path, in: root, entry: words[1])
                    }
                    modified = true
                case "save":
                    try save(root, to: url, format: format)
                    modified = false
                case "revert":
                    if let data = try? Data(contentsOf: url) {
                        root = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                    } else {
                        root = [String: Any]()
                    }
                    modified = false
                case "exit":
                    break commandLoop
                case "help":
                    output(Self.usage)
                default:
                    throw Failure(message: "Unrecognized Command")
                }
            } catch let failure as Failure {
                errorOutput(failure.message + "\n")
                status = 1
            } catch {
                errorOutput("\(name): \(error.localizedDescription)\n")
                status = 1
            }
        }

        if modified {
            do {
                try save(root, to: url, format: format)
            } catch {
                errorOutput("Error Writing File: \(file)\n")
                return 1
            }
        }
        return status
    }

    private func save(_ root: Any, to url: URL, format: PropertyListSerialization.PropertyListFormat) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
        try data.write(to: url)
    }

    private func merging(file: String, into root: Any, at path: [String]) throws -> Any {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
              let other = try? PropertyListSerialization.propertyList(from: data, format: nil)
        else { throw Failure(message: "Merge: Error Reading File: \(file)") }
        var target = try Self.value(at: path, in: root, command: "Merge")
        switch (target, other) {
        case (var dictionary as [String: Any], let additions as [String: Any]):
            for (key, value) in additions {
                if dictionary[key] != nil {
                    errorOutput("Duplicate Entry Was Skipped: \(key)\n")
                } else {
                    dictionary[key] = value
                }
            }
            target = dictionary
        case (var array as [Any], let additions as [Any]):
            array += additions
            target = array
        case (var array as [Any], let addition):
            array.append(addition)
            target = array
        default:
            throw Failure(message: "Merge: Can't Add Entry To Non-Container")
        }
        return path.isEmpty ? target : try Self.setting(target, at: path, in: root)
    }

    // MARK: - Entries

    /// Splits `:CFBundleURLTypes:0:CFBundleURLSchemes` into keys; `\:` keeps a colon in a key.
    static func path(_ entry: String) -> [String] {
        var keys: [String] = []
        var current = ""
        var escaped = false
        for character in entry {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == ":" {
                keys.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        keys.append(current)
        // ":Key" starts with an empty component, and ":" alone means the root.
        if keys.first == "" { keys.removeFirst() }
        if keys.last == "" && keys.count == 1 { keys.removeLast() }
        return keys
    }

    private static func entryName(_ path: [String]) -> String {
        ":" + path.joined(separator: ":")
    }

    private static func value(at path: [String], in root: Any, command: String) throws -> Any {
        var current = root
        for key in path {
            switch current {
            case let dictionary as [String: Any]:
                guard let next = dictionary[key] else {
                    throw Failure(message: "\(command): Entry, \"\(entryName(path))\", Does Not Exist")
                }
                current = next
            case let array as [Any]:
                guard let index = Int(key), array.indices.contains(index) else {
                    throw Failure(message: "\(command): Entry, \"\(entryName(path))\", Does Not Exist")
                }
                current = array[index]
            default:
                throw Failure(message: "\(command): Entry, \"\(entryName(path))\", Does Not Exist")
            }
        }
        return current
    }

    private static func setting(_ value: Any, at path: [String], in root: Any) throws -> Any {
        guard let key = path.first else { return value }
        let rest = Array(path.dropFirst())
        switch root {
        case var dictionary as [String: Any]:
            guard let child = dictionary[key] else {
                throw Failure(message: "Set: Entry, \"\(entryName(path))\", Does Not Exist")
            }
            dictionary[key] = try setting(value, at: rest, in: child)
            return dictionary
        case var array as [Any]:
            guard let index = Int(key), array.indices.contains(index) else {
                throw Failure(message: "Set: Entry, \"\(entryName(path))\", Does Not Exist")
            }
            array[index] = try setting(value, at: rest, in: array[index])
            return array
        default:
            throw Failure(message: "Set: Entry, \"\(entryName(path))\", Does Not Exist")
        }
    }

    private static func adding(_ value: Any, at path: [String], in root: Any, entry: String) throws -> Any {
        guard let key = path.first else {
            throw Failure(message: "Add: \"\(entry)\" Entry Already Exists")
        }
        let rest = Array(path.dropFirst())
        switch root {
        case var dictionary as [String: Any]:
            if rest.isEmpty {
                guard dictionary[key] == nil else {
                    throw Failure(message: "Add: \"\(entry)\" Entry Already Exists")
                }
                dictionary[key] = value
            } else {
                guard let child = dictionary[key] else {
                    throw Failure(message: "Add: Entry, \"\(entry)\", Does Not Exist")
                }
                dictionary[key] = try adding(value, at: rest, in: child, entry: entry)
            }
            return dictionary
        case var array as [Any]:
            if rest.isEmpty {
                // An index past the end (or none) appends.
                let index = Int(key).map { min(max($0, 0), array.count) } ?? array.count
                array.insert(value, at: index)
            } else {
                guard let index = Int(key), array.indices.contains(index) else {
                    throw Failure(message: "Add: Entry, \"\(entry)\", Does Not Exist")
                }
                array[index] = try adding(value, at: rest, in: array[index], entry: entry)
            }
            return array
        default:
            throw Failure(message: "Add: Can't Add Entry To Non-Container")
        }
    }

    private static func deleting(at path: [String], in root: Any, entry: String) throws -> Any {
        guard let key = path.first else { return [String: Any]() }
        let rest = Array(path.dropFirst())
        switch root {
        case var dictionary as [String: Any]:
            guard let child = dictionary[key] else {
                throw Failure(message: "Delete: Entry, \"\(entry)\", Does Not Exist")
            }
            if rest.isEmpty {
                dictionary.removeValue(forKey: key)
            } else {
                dictionary[key] = try deleting(at: rest, in: child, entry: entry)
            }
            return dictionary
        case var array as [Any]:
            guard let index = Int(key), array.indices.contains(index) else {
                throw Failure(message: "Delete: Entry, \"\(entry)\", Does Not Exist")
            }
            if rest.isEmpty {
                array.remove(at: index)
            } else {
                array[index] = try deleting(at: rest, in: array[index], entry: entry)
            }
            return array
        default:
            throw Failure(message: "Delete: Entry, \"\(entry)\", Does Not Exist")
        }
    }

    // MARK: - Values

    private static func make(type: String, text: String) throws -> Any {
        switch type.lowercased() {
        case "string": return text
        case "dict": return [String: Any]()
        case "array": return [Any]()
        case "bool": return parseBool(text)
        case "integer":
            guard let value = Int(text.isEmpty ? "0" : text) else {
                throw Failure(message: "Unrecognized Integer Format")
            }
            return value
        case "real":
            guard let value = Double(text.isEmpty ? "0" : text) else {
                throw Failure(message: "Unrecognized Real Format")
            }
            return value
        case "date":
            return text.isEmpty ? Date() : try parseDate(text)
        case "data":
            return Data(text.utf8)
        default:
            throw Failure(message: "Unrecognized Type: \(type)")
        }
    }

    /// Converts the text of a `Set` to the type of the value it replaces.
    private static func convert(_ text: String, like existing: Any) throws -> Any {
        switch existing {
        case is [String: Any], is [Any]:
            throw Failure(message: "Set: Cannot Perform Set On Containers")
        case is String:
            return text
        case is Data:
            return Data(text.utf8)
        case is Date:
            return try parseDate(text)
        default:
            switch numberKind(existing) {
            case .bool:
                return parseBool(text)
            case .real:
                guard let value = Double(text) else { throw Failure(message: "Unrecognized Real Format") }
                return value
            case .integer:
                guard let value = Int(text) else { throw Failure(message: "Unrecognized Integer Format") }
                return value
            case nil:
                return text
            }
        }
    }

    private static func parseBool(_ text: String) -> Bool {
        ["true", "yes", "1"].contains(text.lowercased())
    }

    private static func parseDate(_ text: String) throws -> Date {
        for format in ["EEE MMM d HH:mm:ss zzz yyyy", "yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if format.hasSuffix("'Z'") { formatter.timeZone = TimeZone(identifier: "UTC") }
            if let date = formatter.date(from: text) { return date }
        }
        throw Failure(message: "Unrecognized Date Format")
    }

    enum NumberKind { case bool, integer, real }

    /// Whether a number read from a property list is a boolean, an integer or a real.
    static func numberKind(_ value: Any) -> NumberKind? {
        switch value {
        case _ where type(of: value) == Bool.self: return .bool
        case is Double where type(of: value) == Double.self, is Float where type(of: value) == Float.self: return .real
        case _ where value is any BinaryInteger: return .integer
        case let number as NSNumber:
            #if canImport(Darwin)
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool }
            #endif
            switch String(cString: number.objCType) {
            case "c", "B": return .bool
            case "f", "d": return .real
            default: return .integer
            }
        default:
            return nil
        }
    }

    /// PlistBuddy's `Print` format.
    static func describe(_ value: Any, indent: String = "") -> String {
        let inner = indent + "    "
        switch value {
        case let dictionary as [String: Any]:
            let lines = dictionary.keys.sorted().map { key in
                "\(inner)\(key) = \(describe(dictionary[key]!, indent: inner))"
            }
            return "Dict {\n" + lines.map { $0 + "\n" }.joined() + "\(indent)}"
        case let array as [Any]:
            let lines = array.map { inner + describe($0, indent: inner) }
            return "Array {\n" + lines.map { $0 + "\n" }.joined() + "\(indent)}"
        case let string as String:
            return string
        case let data as Data:
            return String(decoding: data, as: UTF8.self)
        case let date as Date:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
            return formatter.string(from: date)
        default:
            switch numberKind(value) {
            case .bool: return (value as? Bool ?? (value as? NSNumber)?.boolValue ?? false) ? "true" : "false"
            case .real: return String(format: "%f", (value as? Double) ?? (value as? NSNumber)?.doubleValue ?? 0)
            case .integer: return "\(value)"
            case nil: return "\(value)"
            }
        }
    }

    private static func xml(_ value: Any) throws -> String {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        return String(decoding: data, as: UTF8.self)
    }

    /// Splits a command into words; quotes group words and a backslash escapes a character.
    static func words(_ command: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        for character in command {
            if escaped {
                // Keep `\:` for entry paths, which handle it themselves.
                if character == ":" { current.append("\\") }
                current.append(character)
                escaped = false
                inWord = true
            } else if character == "\\" {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                inWord = true
            } else if character.isWhitespace {
                if inWord { words.append(current) }
                current = ""
                inWord = false
            } else {
                current.append(character)
                inWord = true
            }
        }
        if inWord { words.append(current) }
        return words
    }

    static let usage = """
    Usage: PlistBuddy [-cxh] <file.plist>
        -c "<command>" execute command, then exit (may be repeated)
        -x output will be in the form of an xml plist where appropriate
        -h print the complete help info, with command guide

    Commands: Help, Exit, Save, Revert, Clear [<Type>], Print [<Entry>], Set <Entry> <Value>,
    Add <Entry> <Type> [<Value>], Copy <EntrySrc> <EntryDst>, Delete <Entry>, Merge <file.plist> [<Entry>],
    Import <Entry> <file>

    """
}
