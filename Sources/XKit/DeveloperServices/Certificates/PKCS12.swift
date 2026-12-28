import Crypto
import CryptoExtras
import Foundation
import SwiftASN1

/// The certificates and private keys in a .p12 (PKCS #12, RFC 7292) file, as Keychain Access,
/// OpenSSL and others write them.
struct PKCS12 {
    enum Error: Swift.Error {
        case unreadable
        case wrongPassword
    }

    /// DER
    private(set) var certificates: [Data] = []
    /// PKCS #8 DER
    private(set) var privateKeys: [Data] = []

    init(_ data: Data, password: String) throws {
        do {
            let file = try BER.parse(Array(data)).children(atLeast: 2)
            let contents = try Self.data(in: file[1])
            // "No password" is written in two ways.
            let passwords = password.isEmpty ? [[], [0, 0]] : [Self.bmpString(password)]
            guard let bmpPassword = try passwords.first(where: { password in
                guard file.count > 2 else { return true }
                return try Self.checks(file[2], contents: contents, password: password)
            }) else { throw Error.wrongPassword }
            let passwordBytes = PKCS12Cipher.Password(utf8: Array(password.utf8), bmpString: bmpPassword)

            for content in try BER.parse(contents).children() {
                let parts = try content.children(atLeast: 2)
                let bags: [UInt8]
                if try parts[0].oid() == .pkcs7Encrypted {
                    let encrypted = try parts[1].child(0).child(1).children(atLeast: 3)
                    bags = try PKCS12Cipher(encrypted[1]).decrypt(encrypted[2].octets(), password: passwordBytes)
                } else {
                    bags = try Self.data(in: content)
                }
                try read(bags: BER.parse(bags), password: passwordBytes)
            }
        } catch let error as Error {
            throw error
        } catch {
            throw Error.unreadable
        }
    }

    private mutating func read(bags: ASN1Node, password: PKCS12Cipher.Password) throws {
        for bag in try bags.children() {
            let parts = try bag.children(atLeast: 2)
            let value = try parts[1].child(0)
            switch try parts[0].oid() {
            case .keyBag:
                privateKeys.append(Data(value.encodedBytes))
            case .encryptedKeyBag:
                let encrypted = try value.children(atLeast: 2)
                let key = try PKCS12Cipher(encrypted[0]).decrypt(encrypted[1].octets(), password: password)
                privateKeys.append(Data(key))
            case .certificateBag:
                let certificate = try value.children(atLeast: 2)
                guard try certificate[0].oid() == .x509Certificate else { continue }
                certificates.append(Data(try certificate[1].child(0).octets()))
            case .nestedBags:
                try read(bags: value, password: password)
            default:
                continue // revocation lists and secrets
            }
        }
    }

    /// The bytes of a PKCS #7 "data".
    private static func data(in content: ASN1Node) throws -> [UInt8] {
        let parts = try content.children(atLeast: 2)
        guard try parts[0].oid() == .pkcs7Data else { throw Error.unreadable }
        return try parts[1].child(0).octets()
    }

    /// Whether the file's checksum fits the password.
    private static func checks(_ mac: ASN1Node, contents: [UInt8], password: [UInt8]) throws -> Bool {
        let parts = try mac.children(atLeast: 2)
        let digest = try parts[0].children(atLeast: 2)
        let algorithm = try digest[0].child(0).oid()
        let salt = try parts[1].octets()
        let rounds = parts.count > 2 ? try parts[2].rounds() : 1

        func check<Hash: HashFunction>(_: Hash.Type) throws -> Bool {
            let key = PKCS12Cipher.deriveKey(
                Hash.self, purpose: .mac, password: password, salt: salt, rounds: rounds, count: Hash.Digest.byteCount
            )
            return HMAC<Hash>.isValidAuthenticationCode(
                try digest[1].octets(), authenticating: contents, using: SymmetricKey(data: key)
            )
        }
        return switch algorithm {
        case .sha1: try check(Insecure.SHA1.self)
        case .sha256: try check(SHA256.self)
        case .sha384: try check(SHA384.self)
        case .sha512: try check(SHA512.self)
        default: throw Error.unreadable
        }
    }

    /// UTF-16, high byte first, with a zero at the end.
    private static func bmpString(_ string: String) -> [UInt8] {
        (Array(string.utf16) + [0]).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }
}

/// How a part of a .p12 file is encrypted.
struct PKCS12Cipher {
    struct Password {
        var utf8: [UInt8]
        var bmpString: [UInt8]
    }

    enum Purpose: UInt8 {
        case key = 1, iv = 2, mac = 3
    }

    private enum Algorithm {
        /// The key's size in bytes; a 16-byte key's first half is also its last third.
        case tripleDES(Int)
        case rc2(Int)
        case aes(Int)

        var keySize: Int {
            switch self {
            case .tripleDES(let size), .rc2(let size), .aes(let size): size
            }
        }
    }

    private enum KeyDerivation {
        case pkcs12
        case pbkdf2(KDF.Insecure.PBKDF2.HashFunction, iv: [UInt8])
    }

    private let algorithm: Algorithm
    private let derivation: KeyDerivation
    private let salt: [UInt8]
    private let rounds: Int

    /// From an AlgorithmIdentifier
    init(_ node: ASN1Node) throws {
        let parts = try node.children(atLeast: 2)
        let parameters = try parts[1].children(atLeast: 2)
        switch try parts[0].oid() {
        case .pbeTripleDES: algorithm = .tripleDES(24)
        case .pbeDoubleDES: algorithm = .tripleDES(16)
        case .pbeRC2128: algorithm = .rc2(16)
        case .pbeRC240: algorithm = .rc2(5)
        case .pbes2:
            let function = try parameters[0].children(atLeast: 2)
            let encryption = try parameters[1].children(atLeast: 2)
            guard try function[0].oid() == .pbkdf2 else { throw PKCS12.Error.unreadable }
            algorithm = switch try encryption[0].oid() {
            case .aes128CBC: .aes(16)
            case .aes192CBC: .aes(24)
            case .aes256CBC: .aes(32)
            case .tripleDESCBC: .tripleDES(24)
            default: throw PKCS12.Error.unreadable
            }
            let details = try function[1].children(atLeast: 2)
            // After the salt and the rounds: maybe the key's size, maybe the hash.
            let hash = try details.dropFirst(2).first { $0.identifier == .sequence }?.child(0).oid()
            derivation = .pbkdf2(try Self.hash(hash ?? .hmacSHA1), iv: try encryption[1].octets())
            salt = try details[0].octets()
            rounds = try details[1].rounds()
            return
        default: throw PKCS12.Error.unreadable
        }
        derivation = .pkcs12
        salt = try parameters[0].octets()
        rounds = try parameters[1].rounds()
    }

    private static func hash(_ oid: ASN1ObjectIdentifier) throws -> KDF.Insecure.PBKDF2.HashFunction {
        switch oid {
        case .hmacSHA1: .insecureSHA1
        case .hmacSHA256: .sha256
        case .hmacSHA384: .sha384
        case .hmacSHA512: .sha512
        default: throw PKCS12.Error.unreadable
        }
    }

    func decrypt(_ data: [UInt8], password: Password) throws -> [UInt8] {
        let (key, vector) = try keyAndVector(password)
        let plain: [UInt8]
        switch algorithm {
        case .aes:
            guard data.count.isMultiple(of: 16), !data.isEmpty else { throw PKCS12.Error.unreadable }
            plain = Array(try AES._CBC.decrypt(
                data, using: SymmetricKey(data: key), iv: AES._CBC.IV(ivBytes: vector), noPadding: true
            ))
        case .tripleDES:
            plain = try Self.decryptCBC(data, vector: vector, TripleDES(key: key).decrypt)
        case .rc2:
            plain = try Self.decryptCBC(data, vector: vector, RC2(key: key).decrypt)
        }
        // A wrong password shows here if the file has no checksum.
        let blockSize = vector.count
        guard let padding = plain.last.map(Int.init), 1...blockSize ~= padding,
              plain.suffix(padding).allSatisfy({ $0 == UInt8(padding) })
        else { throw PKCS12.Error.wrongPassword }
        return plain.dropLast(padding)
    }

    private func keyAndVector(_ password: Password) throws -> (key: [UInt8], vector: [UInt8]) {
        switch derivation {
        case .pbkdf2(let hash, let vector):
            let key = try KDF.Insecure.PBKDF2.deriveKey(
                from: password.utf8, salt: salt, using: hash,
                outputByteCount: algorithm.keySize, unsafeUncheckedRounds: rounds
            )
            let blockSize = if case .aes = algorithm { 16 } else { 8 }
            guard vector.count == blockSize else { throw PKCS12.Error.unreadable }
            return (key.withUnsafeBytes { Array($0) }, vector)
        case .pkcs12:
            func derive(_ purpose: Purpose, count: Int) -> [UInt8] {
                Self.deriveKey(
                    Insecure.SHA1.self, purpose: purpose, password: password.bmpString,
                    salt: salt, rounds: rounds, count: count
                )
            }
            return (derive(.key, count: algorithm.keySize), derive(.iv, count: 8))
        }
    }

    /// RFC 7292, appendix B.2
    static func deriveKey<Hash: HashFunction>(
        _: Hash.Type, purpose: Purpose, password: [UInt8], salt: [UInt8], rounds: Int, count: Int
    ) -> [UInt8] {
        let blockSize = Hash.blockByteCount
        func fill(_ bytes: [UInt8]) -> [UInt8] {
            guard !bytes.isEmpty else { return [] }
            let size = (bytes.count + blockSize - 1) / blockSize * blockSize
            return (0..<size).map { bytes[$0 % bytes.count] }
        }
        let start = [UInt8](repeating: purpose.rawValue, count: blockSize)
        var input = fill(salt) + fill(password)
        var output: [UInt8] = []
        while true {
            var hash = Array(Hash.hash(data: start + input))
            for _ in 1..<max(rounds, 1) { hash = Array(Hash.hash(data: hash)) }
            output += hash
            guard output.count < count else { return Array(output.prefix(count)) }
            // Each block of the input grows by the hash (repeated) + 1.
            let addend = (0..<blockSize).map { hash[$0 % hash.count] }
            for block in stride(from: 0, to: input.count, by: blockSize) {
                var carry = 1
                for index in stride(from: blockSize - 1, through: 0, by: -1) {
                    carry += Int(input[block + index]) + Int(addend[index])
                    input[block + index] = UInt8(carry & 0xFF)
                    carry >>= 8
                }
            }
        }
    }

    /// Cipher block chaining with 8-byte blocks
    private static func decryptCBC(
        _ data: [UInt8], vector: [UInt8], _ decrypt: (UInt64) -> UInt64
    ) throws -> [UInt8] {
        guard data.count.isMultiple(of: 8), !data.isEmpty else { throw PKCS12.Error.unreadable }
        var last = UInt64(bigEndianBytes: vector)
        var output: [UInt8] = []
        output.reserveCapacity(data.count)
        for start in stride(from: 0, to: data.count, by: 8) {
            let block = UInt64(bigEndianBytes: data[start..<start + 8])
            output += (decrypt(block) ^ last).bigEndianBytes
            last = block
        }
        return output
    }
}

extension UInt64 {
    init(bigEndianBytes bytes: some Sequence<UInt8>) {
        self = bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    var bigEndianBytes: [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: self >> UInt64(56 - 8 * $0)) }
    }
}

extension ASN1Node {
    fileprivate func children(atLeast count: Int = 0) throws -> [ASN1Node] {
        guard case .constructed(let nodes) = content else { throw PKCS12.Error.unreadable }
        let children = Array(nodes)
        guard children.count >= count else { throw PKCS12.Error.unreadable }
        return children
    }

    fileprivate func child(_ index: Int) throws -> ASN1Node {
        try children(atLeast: index + 1)[index]
    }

    fileprivate func oid() throws -> ASN1ObjectIdentifier {
        try ASN1ObjectIdentifier(berEncoded: self)
    }

    /// An octet string's bytes, which may be in several pieces. The tag may be another one.
    fileprivate func octets() throws -> [UInt8] {
        switch content {
        case .primitive(let bytes): Array(bytes)
        case .constructed(let pieces): try pieces.flatMap { try $0.octets() }
        }
    }

    fileprivate func rounds() throws -> Int {
        let rounds = try Int(berEncoded: self)
        // Far more than any tool writes: a broken file shouldn't take hours.
        guard 1...10_000_000 ~= rounds else { throw PKCS12.Error.unreadable }
        return rounds
    }
}

extension ASN1ObjectIdentifier {
    fileprivate static let pkcs7Data: Self = "1.2.840.113549.1.7.1"
    fileprivate static let pkcs7Encrypted: Self = "1.2.840.113549.1.7.6"
    fileprivate static let keyBag: Self = "1.2.840.113549.1.12.10.1.1"
    fileprivate static let encryptedKeyBag: Self = "1.2.840.113549.1.12.10.1.2"
    fileprivate static let certificateBag: Self = "1.2.840.113549.1.12.10.1.3"
    fileprivate static let nestedBags: Self = "1.2.840.113549.1.12.10.1.6"
    fileprivate static let x509Certificate: Self = "1.2.840.113549.1.9.22.1"

    fileprivate static let pbeTripleDES: Self = "1.2.840.113549.1.12.1.3"
    fileprivate static let pbeDoubleDES: Self = "1.2.840.113549.1.12.1.4"
    fileprivate static let pbeRC2128: Self = "1.2.840.113549.1.12.1.5"
    fileprivate static let pbeRC240: Self = "1.2.840.113549.1.12.1.6"
    fileprivate static let pbes2: Self = "1.2.840.113549.1.5.13"
    fileprivate static let pbkdf2: Self = "1.2.840.113549.1.5.12"

    fileprivate static let tripleDESCBC: Self = "1.2.840.113549.3.7"
    fileprivate static let aes128CBC: Self = "2.16.840.1.101.3.4.1.2"
    fileprivate static let aes192CBC: Self = "2.16.840.1.101.3.4.1.22"
    fileprivate static let aes256CBC: Self = "2.16.840.1.101.3.4.1.42"

    fileprivate static let hmacSHA1: Self = "1.2.840.113549.2.7"
    fileprivate static let hmacSHA256: Self = "1.2.840.113549.2.9"
    fileprivate static let hmacSHA384: Self = "1.2.840.113549.2.10"
    fileprivate static let hmacSHA512: Self = "1.2.840.113549.2.11"
    fileprivate static let sha1: Self = "1.3.14.3.2.26"
    fileprivate static let sha256: Self = "2.16.840.1.101.3.4.2.1"
    fileprivate static let sha384: Self = "2.16.840.1.101.3.4.2.2"
    fileprivate static let sha512: Self = "2.16.840.1.101.3.4.2.3"
}
