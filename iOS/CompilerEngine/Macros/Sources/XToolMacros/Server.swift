import Foundation
import ObservationMacros
import OpenAppleMacrosKit
@_spi(PluginMessage) import SwiftCompilerPluginMessageHandling
import SwiftMacros
import SwiftSyntaxMacros

/// Every module whose macros are in this library, for the compiler's `-load-plugin-library`.
///
/// Naming a macro of each keeps the linker from leaving them out: the compiler asks for them by name.
let modules = ["ObservationMacros", "SwiftMacros"] + OpenAppleMacrosListener.moduleNames
private let macros: [Any.Type] = [ObservableMacro.self, OptionSetMacro.self]

/// Answers a message from the compiler, which calls this instead of starting `swift-plugin-server`.
///
/// Same interface as Swift's own `SwiftInProcPluginServer`: returns true for an error, and the
/// compiler frees the answer. That server has to run on the main thread, which the app needs for
/// itself; this one runs on whichever thread the compiler uses.
@_cdecl("swift_inproc_plugins_handle_message")
public func handleMessage(
    _ input: UnsafePointer<UInt8>,
    _ inputLength: Int,
    _ output: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
    _ outputLength: UnsafeMutablePointer<Int>
) -> Bool {
    let answer: [UInt8]
    let failed: Bool
    do {
        let message = try JSON.decode(HostToPluginMessage.self, from: .init(start: input, count: inputLength))
        answer = try JSON.encode(server.handleMessage(message))
        failed = false
    } catch {
        answer = Array("Internal Error: \(error)".utf8)
        failed = true
    }
    let copy = UnsafeMutableRawPointer.allocate(byteCount: max(answer.count, 1), alignment: 1)
    answer.withUnsafeBytes { copy.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
    output.pointee = copy.assumingMemoryBound(to: UInt8.self)
    outputLength.pointee = answer.count
    return failed
}

/// Finds macros in this library, by name.
private struct Provider: PluginProvider {
    struct NotFound: Error, CustomStringConvertible {
        var description: String
    }

    var features: [PluginFeature] { [.loadPluginLibrary] }

    func loadPluginLibrary(libraryPath: String, moduleName: String) throws {
        guard modules.contains(moduleName) else {
            throw NotFound(description: "xtool has no macros of module '\(moduleName)'")
        }
    }

    func resolveMacro(moduleName: String, typeName: String) throws -> Macro.Type {
        // Mangled names of a struct, an enum and a class
        for kind in ["V", "O", "C"] {
            let name = "\(moduleName.utf8.count)\(moduleName)\(typeName.utf8.count)\(typeName)\(kind)"
            if let macro = _typeByName(name) as? Macro.Type { return macro }
        }
        throw NotFound(description: "xtool has no macro '\(moduleName).\(typeName)'")
    }
}

/// Each compile job has a thread of its own, and tells the server first what it's capable of.
private var server: PluginProviderMessageHandler<Provider> {
    let key = "sh.xtool.macros"
    if let server = Thread.current.threadDictionary[key] as? PluginProviderMessageHandler<Provider> {
        return server
    }
    let server = PluginProviderMessageHandler(provider: Provider())
    Thread.current.threadDictionary[key] = server
    return server
}

/// The modules, separated by commas.
@_cdecl("xtool_macros_modules")
public func macroModules() -> UnsafePointer<CChar> {
    precondition(!macros.isEmpty)
    return UnsafePointer(strdup(modules.joined(separator: ","))!)
}
