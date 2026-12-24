import Foundation
import SwiftyMobileDevice
import libimobiledevice

/// Installs an app the way Xcode does, over `com.apple.streaming_zip_conduit`.
///
/// The app is sent as an uncompressed zip stream (local file headers only, opened by a
/// metadata record and ended where the central directory would start). The device extracts
/// it while it arrives and shows the app's icon with a progress ring on the home screen,
/// instead of receiving a whole .ipa over AFC and unpacking it afterwards.
///
/// Protocol as documented by pymobiledevice3's `streaming_zip_conduit.py`.
final class StreamingInstaller {
    struct ServiceError: Swift.Error, LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    private static let serviceName = "com.apple.streaming_zip_conduit"
    private static let standardDirectoryMode: UInt32 = 0o040755
    private static let standardFileMode: UInt32 = 0o100644
    private static let chunkSize = 1 << 20

    private let client: service_client_t

    init(device: Device, lockdown: LockdownClient) throws {
        let service = try LockdownClient.ServiceDescriptor(client: lockdown, serviceIdentifier: Self.serviceName)
        var client: service_client_t?
        let result = service_client_new(device.raw, service.raw, &client)
        guard result == SERVICE_E_SUCCESS, let client else {
            throw ServiceError(message: "Couldn't start \(Self.serviceName) (error \(result.rawValue))")
        }
        self.client = client
    }

    deinit { service_client_free(client) }

    /// Streams `app` (a .app directory) and installs it.
    func install(
        app: URL,
        uploadProgress: (Double) -> Void,
        installProgress: (String, Double?) -> Void
    ) async throws {
        let entries = try Self.withMetadata(Self.entries(forApp: app))
        try send(plist: [
            "InstallOptionsDictionary": ["PackageType": "Customer"],
            "InstallTransferredDirectory": true,
            "MediaSubdir": "PublicStaging/xtool-\(UUID().uuidString).ipa",
            "UserInitiatedTransfer": false,
        ])

        let total = Double(max(entries.reduce(0) { $0 + $1.size }, 1))
        var sent = 0
        for entry in entries {
            await Task.yield()
            try Task.checkCancellation()
            try send(entry.header)
            try entry.forEachChunk { chunk in
                try send(chunk)
                sent += chunk.count
                uploadProgress(Double(sent) / total)
            }
        }
        // where the central directory would begin; the directory itself is never sent
        try send(Data("PK\u{01}\u{02}".utf8))
        uploadProgress(1)

        while true {
            try Task.checkCancellation()
            let response = try receivePlist()
            if let error = response["Error"] {
                throw ServiceError(message: "The device couldn't receive the app: \(error)")
            }
            let progress = response["InstallProgressDict"] as? [String: Any] ?? [:]
            if let error = progress["Error"] {
                let description = progress["ErrorDescription"].map { ": \($0)" } ?? ""
                throw ServiceError(message: "\(error)\(description)")
            }
            if let status = progress["Status"] as? String, status != "Complete" {
                installProgress(status, (progress["PercentComplete"] as? Int).map { Double($0) / 100 })
            }
            if response["Status"] as? String == "DataComplete" { break }
        }
    }

    // MARK: - Zip stream

    struct Entry {
        var name: String
        var mode: UInt32
        var size: Int
        var crc: UInt32
        /// The file's contents; nil for directories.
        var source: Source?

        enum Source {
            case data(Data)
            case file(URL)
        }

        var header: Data {
            let standard = mode & 0o170000 == 0o040000 ? StreamingInstaller.standardDirectoryMode
                : StreamingInstaller.standardFileMode
            var extra = Data()
            if mode != standard {
                // StreamingZip's own extra field: the entry's mode
                extra.append(contentsOf: Array("SZ".utf8))
                extra.appendLE(UInt16(2))
                extra.appendLE(UInt16(truncatingIfNeeded: mode))
            }
            return localHeader(extra: extra)
        }

        func localHeader(extra: Data) -> Data {
            let name = Data(self.name.utf8)
            var header = Data()
            header.appendLE(UInt32(0x04034B50)) // local file header
            header.appendLE(UInt16(20)) // version needed
            header.appendLE(UInt16(0)) // flags
            header.appendLE(UInt16(0)) // stored
            header.appendLE(UInt16(0)) // time
            header.appendLE(UInt16(0x21)) // date
            header.appendLE(crc)
            header.appendLE(UInt32(size))
            header.appendLE(UInt32(size))
            header.appendLE(UInt16(name.count))
            header.appendLE(UInt16(extra.count))
            return header + name + extra
        }

        /// The entry's record in the central directory of a regular zip file.
        func centralDirectoryRecord(localHeaderOffset: Int) -> Data {
            let name = Data(self.name.utf8)
            var record = Data()
            record.appendLE(UInt32(0x02014B50)) // central directory header
            record.appendLE(UInt16(3 << 8 | 20)) // made on Unix, so the mode below counts
            record.appendLE(UInt16(20)) // version needed
            record.appendLE(UInt16(0)) // flags
            record.appendLE(UInt16(0)) // stored
            record.appendLE(UInt16(0)) // time
            record.appendLE(UInt16(0x21)) // date
            record.appendLE(crc)
            record.appendLE(UInt32(size))
            record.appendLE(UInt32(size))
            record.appendLE(UInt16(name.count))
            record.appendLE(UInt16(0)) // extra field
            record.appendLE(UInt16(0)) // comment
            record.appendLE(UInt16(0)) // disk
            record.appendLE(UInt16(0)) // internal attributes
            record.appendLE(mode << 16)
            record.appendLE(UInt32(localHeaderOffset))
            return record + name
        }

        func forEachChunk(_ body: (Data) throws -> Void) throws {
            switch source {
            case nil:
                return
            case .data(let data):
                try body(data)
            case .file(let url):
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                while let chunk = try handle.read(upToCount: StreamingInstaller.chunkSize), !chunk.isEmpty {
                    try body(chunk)
                }
            }
        }
    }

    /// Entries for an unpackaged .app, laid out under Payload/ as in an .ipa.
    static func entries(forApp app: URL) throws -> [Entry] {
        let root = "Payload/\(app.lastPathComponent)"
        var entries = [directory("Payload"), directory(root)]
        try addContents(of: app, prefix: root, to: &entries)
        return entries
    }

    /// Entries for `directory` and everything in it.
    static func entries(under directory: URL) throws -> [Entry] {
        let root = directory.lastPathComponent
        var entries = [Self.directory(root)]
        try addContents(of: directory, prefix: root, to: &entries)
        return entries
    }

    private static func addContents(of directory: URL, prefix: String, to entries: inout [Entry]) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        for name in names {
            let url = directory.appendingPathComponent(name)
            let path = "\(prefix)/\(name)"
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let permissions = (attributes[.posixPermissions] as? NSNumber)?.uint32Value ?? 0o644
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory:
                entries.append(Self.directory(path, mode: 0o040000 | permissions))
                try addContents(of: url, prefix: path, to: &entries)
            case .typeSymbolicLink:
                let target = Data(try FileManager.default.destinationOfSymbolicLink(atPath: url.path).utf8)
                entries.append(Entry(
                    name: path, mode: 0o120000 | permissions, size: target.count,
                    crc: CRC32.checksum(target), source: .data(target)
                ))
            case .typeRegular:
                let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                guard size <= Int(UInt32.max) else {
                    throw ServiceError(message: "\(name) is larger than 4 GiB, which streaming install can't carry")
                }
                entries.append(Entry(
                    name: path, mode: 0o100000 | permissions, size: size,
                    crc: try CRC32.checksum(fileAt: url), source: .file(url)
                ))
            default:
                continue
            }
        }
    }

    private static func directory(_ name: String, mode: UInt32 = standardDirectoryMode) -> Entry {
        Entry(name: name.hasSuffix("/") ? name : name + "/", mode: mode, size: 0, crc: 0, source: nil)
    }

    /// Prepends the metadata record that lets the device extract the stream as it arrives.
    static func withMetadata(_ entries: [Entry]) throws -> [Entry] {
        let metadata = try PropertyListSerialization.data(fromPropertyList: [
            "RecordCount": entries.count + 2,
            "StandardDirectoryPerms": Int(standardDirectoryMode),
            "StandardFilePerms": Int(standardFileMode),
            "TotalUncompressedBytes": entries.reduce(0) { $0 + $1.size },
            "Version": 2,
        ] as [String: Any], format: .xml, options: 0)
        return [
            directory("META-INF"),
            Entry(
                name: "META-INF/com.apple.ZipMetadata.plist", mode: standardFileMode, size: metadata.count,
                crc: CRC32.checksum(metadata), source: .data(metadata)
            ),
        ] + entries
    }

    // MARK: - Transport

    private func send(_ data: Data) throws {
        var offset = 0
        while offset < data.count {
            var sent: UInt32 = 0
            let result = data.withUnsafeBytes { buffer in
                let base = buffer.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                return service_send(client, base, UInt32(data.count - offset), &sent)
            }
            guard result == SERVICE_E_SUCCESS else {
                throw ServiceError(message: "Lost the connection while sending the app (error \(result.rawValue))")
            }
            offset += Int(sent)
        }
    }

    private func send(plist: [String: Any]) throws {
        let body = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        var packet = Data()
        packet.appendBE(UInt32(body.count))
        try send(packet + body)
    }

    private func receive(count: Int, timeout: UInt32) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            var received: UInt32 = 0
            let result = data.withUnsafeMutableBytes { buffer in
                let base = buffer.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                return service_receive_with_timeout(client, base, UInt32(count - offset), &received, timeout)
            }
            offset += Int(received)
            if result == SERVICE_E_TIMEOUT { continue }
            guard result == SERVICE_E_SUCCESS else {
                throw ServiceError(message: "Lost the connection while installing (error \(result.rawValue))")
            }
        }
        return data
    }

    private func receivePlist() throws -> [String: Any] {
        // installing a big app can take a while between updates
        let length = try receive(count: 4, timeout: 60_000).reduce(0) { $0 << 8 | Int($1) }
        let body = try receive(count: length, timeout: 60_000)
        guard let plist = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any] else {
            throw ServiceError(message: "The device sent an unexpected reply")
        }
        return plist
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    static func update(_ crc: UInt32, with data: Data) -> UInt32 {
        var value = ~crc
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
            }
        }
        return ~value
    }

    static func checksum(_ data: Data) -> UInt32 {
        update(0, with: data)
    }

    static func checksum(fileAt url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: UInt32 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            crc = update(crc, with: chunk)
        }
        return crc
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    fileprivate mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
