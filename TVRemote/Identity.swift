import Foundation
import Security

// Store one atomic record per TV. Only a successful pairing replaces the last pin.
struct RemoteIdentity: Codable {
    let privateKey: Data
    let certificate: Data
    var pinnedServer: Data?

    static func generate() throws -> RemoteIdentity {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
              let secret = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              let publicKey = SecKeyCopyPublicKey(key),
              let publicBytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw RemoteError.identity
        }
        let certificate = try DER.certificate(for: publicBytes, signedBy: key)
        return RemoteIdentity(privateKey: secret, certificate: certificate)
    }

    func tlsIdentity() throws -> sec_identity_t {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(privateKey as CFData, attributes as CFDictionary, nil),
              let cert = SecCertificateCreateWithData(nil, certificate as CFData),
              let identity = SecIdentityCreate(nil, cert, key),
              let tls = sec_identity_create(identity) else { throw RemoteError.identity }
        return tls
    }

    static func publicNumbers(_ certificate: Data) throws -> Data {
        guard let cert = SecCertificateCreateWithData(nil, certificate as CFData),
              let key = SecCertificateCopyKey(cert),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data? else {
            throw RemoteError.identity
        }
        return try DER.rsaNumbers(bytes)
    }

    static let service = "TVRemote.v2.identity"

    static func load(_ id: String) throws -> RemoteIdentity? {
        try LocalCredential.read(Self.self, service: service, id: id)
    }

    func save(_ id: String) throws {
        try LocalCredential.write(self, service: Self.service, id: id)
    }
}

enum LocalCredential {
    private static func query(_ service: String, _ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id]
    }

    static func read<T: Decodable>(_ type: T.Type, service: String, id: String) throws -> T? {
        var attributes = query(service, id)
        attributes[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw RemoteError.keychain(status) }
        return try PropertyListDecoder().decode(type, from: data)
    }

    static func remove(service: String, id: String) throws {
        let status = SecItemDelete(query(service, id) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw RemoteError.keychain(status) }
    }

    static func write<T: Encodable>(_ record: T, service: String, id: String,
                                    accessibility: CFString = kSecAttrAccessibleWhenUnlockedThisDeviceOnly) throws {
        let attributes = query(service, id)
        let values: [CFString: Any] = [
            kSecValueData: try PropertyListEncoder().encode(record),
            kSecAttrAccessible: accessibility
        ]
        var status = SecItemAdd(attributes.merging(values) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(attributes as CFDictionary, values as CFDictionary)
        }
        guard status == errSecSuccess else { throw RemoteError.keychain(status) }
    }
}

// Only the fixed X.509 client certificate and PKCS#1 public key used by this service.
enum DER {
    private static func element(_ tag: UInt8, _ bytes: Data) -> Data {
        var header = Data([tag])
        let count = bytes.count
        if count < 128 {
            header.append(UInt8(count))
        } else if count < 256 {
            header.append(contentsOf: [0x81, UInt8(count)])
        } else {
            header.append(contentsOf: [0x82, UInt8(count >> 8), UInt8(truncatingIfNeeded: count)])
        }
        return header + bytes
    }

    static func certificate(for publicKey: Data, signedBy key: SecKey) throws -> Data {
        let rsa = Data([0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01])
        let sha256RSA = element(0x30, rsa + Data([11, 5, 0]))
        let rsaEncryption = element(0x30, rsa + Data([1, 5, 0]))
        let subjectKey = element(0x30, rsaEncryption + element(3, Data([0]) + publicKey))
        let commonName = Data([6, 3, 0x55, 4, 3]) + element(12, Data("TVRemote".utf8))
        let name = element(0x30, element(0x31, element(0x30, commonName)))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        func time(_ date: Date) -> Data {
            let generalized = date.timeIntervalSince1970 >= 2524608000
            formatter.dateFormat = generalized ? "yyyyMMddHHmmss'Z'" : "yyMMddHHmmss'Z'"
            return element(generalized ? 24 : 23, Data(formatter.string(from: date).utf8))
        }
        let validity = element(0x30, time(Date(timeIntervalSinceNow: -86400)) + time(Date(timeIntervalSinceNow: 315360000)))
        let serial = withUnsafeBytes(of: UUID().uuid) { element(2, Data([1]) + Data($0)) }
        let version = Data([0xa0, 3, 2, 1, 2])
        let tbs = element(0x30, version + serial + sha256RSA + name + validity + name + subjectKey)
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, tbs as CFData, nil) as Data? else {
            throw RemoteError.identity
        }
        return element(0x30, tbs + sha256RSA + element(3, Data([0]) + signature))
    }

    static func rsaNumbers(_ bytes: Data) throws -> Data {
        var cursor = bytes.startIndex
        func read(_ tag: UInt8) throws -> Data {
            guard bytes.endIndex - cursor >= 2, bytes[cursor] == tag else { throw RemoteError.identity }
            cursor += 2
            var length = Int(bytes[cursor - 1])
            if length >= 128 {
                let count = length - 128
                guard (1...3).contains(count), bytes.endIndex - cursor >= count else { throw RemoteError.identity }
                length = 0
                for _ in 0..<count {
                    length = length * 256 + Int(bytes[cursor])
                    cursor += 1
                }
            }
            guard length > 0, length <= bytes.endIndex - cursor else { throw RemoteError.identity }
            let content = bytes[cursor..<(cursor + length)]
            cursor += length
            return content
        }
        let sequence = try read(0x30)
        guard cursor == bytes.endIndex else { throw RemoteError.identity }
        cursor = sequence.startIndex
        let modulus = try read(2).drop(while: { $0 == 0 })
        let exponent = try read(2).drop(while: { $0 == 0 })
        guard cursor == sequence.endIndex, !modulus.isEmpty, !exponent.isEmpty else { throw RemoteError.identity }
        return Data(modulus) + Data(exponent)
    }
}
