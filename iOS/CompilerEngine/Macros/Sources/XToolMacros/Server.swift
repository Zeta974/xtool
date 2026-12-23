import Foundation
import ObservationMacros
import OpenAppleMacrosKit
@_spi(PluginMessage) import SwiftCompilerPluginMessageHandling
@_spi(PluginMessage) import SwiftLibraryPluginProvider
import SwiftMacros

/// Every module whose macros are in this library, for the compiler's `-load-plugin-library`.
///
/// Naming a macro of each keeps the linker from leaving them out: the compiler asks for them by name.
let modules = ["ObservationMacros", "SwiftMacros"] + OpenAppleMacrosListener.moduleNames
private let macros: [Any.Type] = [ObservableMacro.self, OptionSetMacro.self]

/// Answers a message from the compiler, which calls this instead of starting `swift-plugin-server`.
///
/// Same interface as Swift's own `SwiftInProcPluginServer`: returns true for an error, and the
/// compiler frees the answer.
@_cdecl("swift_inproc_plugins_handle_message")
@MainActor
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

@MainActor
private let server = PluginProviderMessageHandler(provider: LibraryPluginProvider.shared)

/// The modules, separated by commas.
@_cdecl("xtool_macros_modules")
public func macroModules() -> UnsafePointer<CChar> {
    precondition(!macros.isEmpty)
    return UnsafePointer(strdup(modules.joined(separator: ","))!)
}
