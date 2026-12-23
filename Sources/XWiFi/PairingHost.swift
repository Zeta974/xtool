#if canImport(Darwin)
import Darwin
import dnssd
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(DeviceLink)
import DeviceLink
#endif
import Foundation
import NIOCore

/// How pairing from a device's settings is going.
public enum PairingEvent: Sendable, Hashable {
    /// The device can now find this app, under this name.
    case waiting(name: String)
    /// The person has to type this code on the device.
    case code(String)
    /// That try failed, but the device can try again.
    case failed(String)
    case paired(WiFiDeviceServer.PairedDevice)
}


// `PairingHost.listen` hides the system's.
private func systemListen(_ socket: CInt, _ backlog: CInt) -> CInt { listen(socket, backlog) }

/// Shows up as a computer in the Developer Mode settings of the iPhones on this Wi-Fi,
/// including the one this runs on, and pairs with the one that picks it.
final class PairingHost: @unchecked Sendable {
    enum Error: LocalizedError {
        case localNetworkDenied
        case advertising(Int32)
        case system(String)

        var errorDescription: String? {
            switch self {
            case .localNetworkDenied:
                "xtool may not use the local network. Allow it in iOS Settings › Privacy & Security › Local Network."
            case .advertising(let code): "Devices can't be told about this app (Bonjour error \(code))."
            case .system(let message): "Can't wait for a device: \(message)"
            }
        }
    }

    typealias Continuation = AsyncThrowingStream<PairingEvent, any Swift.Error>.Continuation

    private struct Info: Decodable {
        var identifier: String
        var txt: [String: String]
    }

    private struct Peer: Decodable {
        var udid: String
        var name: String
        var pairing: String
    }

    private static let service = "_remotepairing-pairable-host._tcp"

    private let name: String
    private let continuation: Continuation
    private let lock = NSLock()
    private var isCancelled = false
    /// The device we're talking to, to hang up when cancelled.
    private var peerSocket: CInt?

    static func events(name: String) -> AsyncThrowingStream<PairingEvent, any Swift.Error> {
        AsyncThrowingStream { continuation in
            let host = PairingHost(name: name, continuation: continuation)
            continuation.onTermination = { _ in host.cancel() }
            // It blocks for as long as the person needs, so it gets its own thread.
            let thread = Thread {
                do {
                    try host.run()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            thread.name = "Pairing"
            thread.start()
        }
    }

    private init(name: String, continuation: Continuation) {
        self.name = name
        self.continuation = continuation
    }

    private func cancel() {
        lock.withLock {
            isCancelled = true
            if let peerSocket { shutdown(peerSocket, CInt(SHUT_RDWR)) }
        }
    }

    private var cancelled: Bool { lock.withLock { isCancelled } }

    // MARK: - Waiting for a device

    private func run() throws {
        try DeviceLinkCall.prepare()
        var rawInfo: UnsafeMutablePointer<CChar>?
        var rawError: UnsafeMutablePointer<CChar>?
        let host = xdl_host_create(name, &rawInfo, &rawError)
        let message = DeviceLinkCall.take(rawError)
        guard let host else { throw Error.system(message ?? "?") }
        defer { xdl_host_free(host) }
        let info = try JSONDecoder().decode(Info.self, from: Data((DeviceLinkCall.take(rawInfo) ?? "").utf8))

        let (listener, port) = try Self.listen()
        defer { close(listener) }
        let advertisement = try Advertisement(
            name: info.identifier, type: Self.service, port: port, txt: info.txt
        )
        defer { withExtendedLifetime(advertisement) {} }
        continuation.yield(.waiting(name: name))

        while !cancelled {
            try advertisement.check()
            // Short waits, to notice being cancelled.
            var request = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&request, 1, 250) > 0 else { continue }
            let socket = accept(listener, nil, nil)
            guard socket >= 0 else { continue }
            defer { close(socket) }
            if let device = try pair(host, over: socket) {
                continuation.yield(.paired(device))
                return
            }
        }
    }

    private func pair(_ host: OpaquePointer, over socket: CInt) throws -> WiFiDeviceServer.PairedDevice? {
        let proceed = lock.withLock {
            peerSocket = socket
            return !isCancelled
        }
        defer { lock.withLock { peerSocket = nil } }
        guard proceed else { return nil }

        let peerAddress = Self.address(of: socket, using: getpeername)
        let ownAddress = Self.address(of: socket, using: getsockname)
        let progress = Progress(continuation: continuation)
        var error: UnsafeMutablePointer<CChar>?
        let result = withExtendedLifetime(progress) {
            xdl_host_pair(host, socket, { code, context in
                guard let code, let context else { return }
                Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue().show(String(cString: code))
            }, Unmanaged.passUnretained(progress).toOpaque(), &error)
        }
        let message = DeviceLinkCall.take(error)
        guard let result = DeviceLinkCall.take(result) else {
            // Something else on the network can connect here too. Only a device gets as far as a code.
            if progress.showedCode, !cancelled { continuation.yield(.failed(message ?? "Pairing failed.")) }
            return nil
        }
        let peer = try JSONDecoder().decode(Peer.self, from: Data(result.utf8))
        let isThisDevice = peerAddress.map { $0 == ownAddress || Self.ownAddresses().contains($0) } ?? false
        // A link-local address needs its interface to be of use, so it isn't worth keeping.
        let address = isThisDevice ? nil : peerAddress.flatMap { $0.hasPrefix("fe80") ? nil : $0 }
        return .init(try RemotePairings.save(
            Data(peer.pairing.utf8), udid: peer.udid, name: peer.name,
            isThisDevice: isThisDevice, address: address
        ))
    }

    private final class Progress: @unchecked Sendable {
        private let continuation: Continuation
        private let lock = NSLock()
        private var shown = false

        init(continuation: Continuation) { self.continuation = continuation }

        var showedCode: Bool { lock.withLock { shown } }

        func show(_ code: String) {
            lock.withLock { shown = true }
            continuation.yield(.code(code))
        }
    }

    // MARK: - Sockets

    /// A socket for connections at a port of the system's choice: over IPv4 and IPv6 with the
    /// system's Bonjour, else just the IPv4 that ``BonjourAdvertisement`` tells devices about.
    private static func listen() throws -> (socket: CInt, port: UInt16) {
        func check(_ result: CInt) throws {
            if result < 0 { throw Error.system(String(cString: strerror(errno))) }
        }
        #if canImport(Darwin)
        let listener = socket(AF_INET6, SOCK_STREAM, 0)
        #elseif canImport(Android)
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let listener = socket(AF_INET, CInt(SOCK_STREAM.rawValue), 0)
        #endif
        try check(listener)
        do {
            #if canImport(Darwin)
            var off: CInt = 0
            try check(setsockopt(listener, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<CInt>.size)))
            var address = sockaddr_in6()
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            #else
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            #endif
            var length = socklen_t(MemoryLayout.size(ofValue: address))
            try withUnsafeMutablePointer(to: &address) { pointer in
                try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    try check(bind(listener, address, length))
                    try check(getsockname(listener, address, &length))
                }
            }
            try check(systemListen(listener, 4))
            #if canImport(Darwin)
            return (listener, UInt16(bigEndian: address.sin6_port))
            #else
            return (listener, UInt16(bigEndian: address.sin_port))
            #endif
        } catch {
            close(listener)
            throw error
        }
    }

    private static func address(
        of socket: CInt,
        using get: (CInt, UnsafeMutablePointer<sockaddr>?, UnsafeMutablePointer<socklen_t>?) -> CInt
    ) -> String? {
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let found = withUnsafeMutablePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                get(socket, address, &length) == 0
                    && getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            }
        }
        guard found else { return nil }
        let text = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return LocalNetwork.plainAddress(text)
    }

    private static func ownAddresses() -> Set<String> {
        Set(((try? System.enumerateDevices()) ?? []).compactMap(\.address?.ipAddress).map(LocalNetwork.plainAddress))
    }
}

#if canImport(Darwin)
/// A Bonjour service, for as long as this exists.
private final class Advertisement: @unchecked Sendable {
    private var service: DNSServiceRef?
    private let queue = DispatchQueue(label: "sh.xtool.pairing.bonjour")
    private let lock = NSLock()
    private var failure: Int32?

    init(name: String, type: String, port: UInt16, txt: [String: String]) throws {
        let record = txt.sorted { $0.key < $1.key }.reduce(into: Data()) { record, entry in
            let text = Data("\(entry.key)=\(entry.value)".utf8.prefix(255))
            record.append(UInt8(text.count))
            record.append(text)
        }
        let error = record.withUnsafeBytes { bytes in
            DNSServiceRegister(
                &service, 0, 0, name, type, nil, nil, port.bigEndian,
                UInt16(bytes.count), bytes.baseAddress,
                { _, _, error, _, _, _, context in
                    guard error != kDNSServiceErr_NoError, let context else { return }
                    Unmanaged<Advertisement>.fromOpaque(context).takeUnretainedValue().fail(error)
                },
                Unmanaged.passUnretained(self).toOpaque()
            )
        }
        guard error == kDNSServiceErr_NoError, let service else { throw Self.error(error) }
        DNSServiceSetDispatchQueue(service, queue)
    }

    deinit {
        // On its queue, so no callback runs during or after this.
        queue.sync {
            if let service { DNSServiceRefDeallocate(service) }
        }
    }

    /// Throws if iOS refused, which it only says a moment later.
    func check() throws {
        if let failure = lock.withLock({ failure }) { throw Self.error(failure) }
    }

    private func fail(_ error: Int32) {
        lock.withLock { failure = error }
    }

    private static func error(_ code: Int32) -> PairingHost.Error {
        code == Int32(kDNSServiceErr_PolicyDenied) ? .localNetworkDenied : .advertising(code)
    }
}
#else
private typealias Advertisement = BonjourAdvertisement
#endif
