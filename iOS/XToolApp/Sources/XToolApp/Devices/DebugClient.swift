import Foundation

struct DebugRequest: Sendable {
    var target: DebugTarget
    var udid: String
}

enum DebugCommand: Sendable {
    case pause, resume, stop
    /// What the person typed
    case line(String)
}

enum DebugEvent: Sendable {
    /// What's done before the app opens
    case stage(String, progress: Double?)
    case started(pid: UInt32)
    /// From the app's `print`
    case output(String)
    /// From the device's log
    case system(LogEntry)
    /// In percent of one core, and in bytes
    case metrics(cpu: Double?, memory: Double?)
    case paused(DebugPause)
    case resumed
    /// To what the person typed
    case answer(String)
    case ended(String)
}

/// Where and why an app stands still.
struct DebugPause: Hashable, Sendable {
    var title: String
    var isCrash: Bool
    var frames: [DebugFrame]
}

/// A function that the app is in.
struct DebugFrame: Hashable, Sendable {
    var image: String
    var function: String
    var file: String?
    var line: Int?
    /// Whether it's the app's own code, not the system's
    var isInApp: Bool

    /// "EventsView.swift:42" if that's known
    var place: String {
        guard let file, let line else { return function }
        return "\(file.split(separator: "/").last ?? ""):\(line)"
    }
}
