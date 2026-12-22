import Foundation
import CryptoKit

enum RemoteError: LocalizedError {
    case invalidPacket, invalidCode, pairingRejected, changedTV, identity, keychain(OSStatus), unsupported

    var errorDescription: String? {
        switch self {
        case .invalidPacket: return String(localized: "response_invalid")
        case .invalidCode: return String(localized: "bad_code")
        case .pairingRejected: return String(localized: "pair_rejected")
        case .changedTV: return String(localized: "identity_check")
        case .identity: return String(localized: "no_identity")
        case .keychain(let status): return String(format: String(localized: "keychain_error"), String(status))
        case .unsupported: return String(localized: "no_keys")
        }
    }
}

// Android TV Remote v2 uses a varint byte length before each protobuf message.
enum Wire {
    static func varint(_ number: Int) -> Data {
        var value = UInt64(truncatingIfNeeded: number)
        var bytes = Data()
        while value >= 128 {
            bytes.append(UInt8(truncatingIfNeeded: value) | 128)
            value >>= 7
        }
        bytes.append(UInt8(value))
        return bytes
    }

    static func number(_ field: Int, _ value: Int) -> Data {
        varint(field << 3) + varint(value)
    }

    static func bytes(_ field: Int, _ data: Data) -> Data {
        varint(field << 3 | 2) + frame(data)
    }

    static func string(_ field: Int, _ value: String) -> Data {
        bytes(field, Data(value.utf8))
    }

    static func frame(_ payload: Data) -> Data {
        varint(payload.count) + payload
    }

    static func read(_ data: Data, _ index: inout Int) throws -> Int? {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard index < data.endIndex else { return nil }
            let byte = data[index]
            index += 1
            guard shift < 63 || byte < 2 else { throw RemoteError.invalidPacket }
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return Int(truncatingIfNeeded: value) }
        }
        throw RemoteError.invalidPacket
    }
}

struct FrameReader {
    private var buffer = Data()

    mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames = [Data]()
        while !buffer.isEmpty {
            var index = buffer.startIndex
            guard let length = try Wire.read(buffer, &index) else { break }
            guard (1...1_048_576).contains(length) else { throw RemoteError.invalidPacket }
            guard length <= buffer.endIndex - index else { break }
            frames.append(buffer.subdata(in: index..<(index + length)))
            buffer.removeSubrange(buffer.startIndex..<(index + length))
        }
        return frames
    }
}

struct Message {
    private(set) var numbers: [Int: Int] = [:]
    private(set) var fields: [Int: Data] = [:]

    init(_ data: Data) throws {
        var index = data.startIndex
        while index < data.endIndex {
            guard let tag = try Wire.read(data, &index), (8...0xffff_ffff).contains(tag) else {
                throw RemoteError.invalidPacket
            }
            let field = tag >> 3
            switch tag & 7 {
            case 0:
                guard let value = try Wire.read(data, &index) else { throw RemoteError.invalidPacket }
                numbers[field] = value
            case 2:
                guard let size = try Wire.read(data, &index), size >= 0, size <= data.endIndex - index else {
                    throw RemoteError.invalidPacket
                }
                fields[field] = data.subdata(in: index..<(index + size))
                index += size
            case 1: index += 8
            case 5: index += 4
            default: throw RemoteError.invalidPacket
            }
            guard index <= data.endIndex else { throw RemoteError.invalidPacket }
        }
    }

    func child(_ field: Int) throws -> Message? {
        try fields[field].map(Message.init)
    }
}

enum Pairing {
    static func envelope(_ field: Int, _ body: Data) -> Data {
        Wire.number(1, 2) + Wire.number(2, 200) + Wire.bytes(field, body)
    }

    static let request = envelope(10, Wire.string(1, "atvremote") + Wire.string(2, "TVRemote"))
    static let encoding = Wire.bytes(1, Wire.number(1, 3) + Wire.number(2, 6))
    static let options = envelope(20, encoding + Wire.number(3, 1))
    static let configuration = envelope(30, encoding + Wire.number(2, 1))

    static func proof(code: String, client: Data, server: Data) throws -> Data {
        guard code.utf8.count == 6, code.utf8.allSatisfy({ $0.isASCIIHex }),
              let value = UInt32(code, radix: 16) else { throw RemoteError.invalidCode }
        let nonce = Data([UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
        let hash = Data(SHA256.hash(data: client + server + nonce))
        guard hash.first == UInt8(value >> 16) else { throw RemoteError.invalidCode }
        return envelope(40, Wire.bytes(1, hash))
    }
}

private extension UInt8 {
    var isASCIIHex: Bool {
        (48...57).contains(self) || (65...70).contains(self) || (97...102).contains(self)
    }
}

enum TVKey: Int {
    case wake = 224
    case home = 3, back = 4, up = 19, down = 20, left = 21, right = 22, ok = 23
    case louder = 24, quieter = 25, power = 26, enter = 66, delete = 67
    case play = 126, pause = 127
    case playPause = 85, rewind = 89, fastForward = 90, mute = 164, input = 178
    // Android KeyEvent direct input keys. The input menu itself is key 178.
    case hdmi1 = 243, hdmi2 = 244, hdmi3 = 245, hdmi4 = 246

    enum Action: Int { case longStart = 1, longEnd = 2, tap = 3 }

    var isPower: Bool { self == .power || self == .wake }
    var isVolume: Bool { self == .louder || self == .quieter || self == .mute }
    var packet: Data { packet(.tap) }

    func packet(_ action: Action) -> Data {
        Wire.bytes(10, Wire.number(1, rawValue) + Wire.number(2, action.rawValue))
    }
}

struct Features: OptionSet {
    let rawValue: Int
    static let ping = Features(rawValue: 1)
    static let keys = Features(rawValue: 2)
    static let ime = Features(rawValue: 4)
    static let voice = Features(rawValue: 8)
    static let power = Features(rawValue: 32)
    static let volume = Features(rawValue: 64)
    static let links = Features(rawValue: 512)
    static let supported: Features = [.ping, .keys, .ime, .voice, .power, .volume, .links]
}

struct ControlSession {
    private(set) var features: Features = []
    private(set) var started = false
    private(set) var sony: Bool?
    private(set) var needsWakeToggle = false
    static let wakeSettleDelay = Duration.milliseconds(200)

    // Only use on a newly authenticated connection. This BRAVIA reports standby
    // over Remote v2 but ignores WAKEUP. Never infer the quirk from a friendly name.
    func powerKeyAfterConnect(turnOn: Bool) -> TVKey? {
        guard started, features.contains(.power), let powerOn, powerOn != turnOn else { return nil }
        return turnOn && !needsWakeToggle ? .wake : .power
    }

    private(set) var powerOn: Bool?
    private(set) var canWake: Bool?
    private(set) var isMuted: Bool?
    private(set) var volumeUnavailable = false
    private(set) var volumeLevel: Int?
    private(set) var volumeMax: Int?
    private(set) var appPackage: String?

    private(set) var keyboardRequest = 0
    private var keyboardSequence = 0
    private var focusedIME: Int?
    private var focusedField: Int?
    private var batchCounters = (ime: 0, field: 0)

    static func samsung(powerOn: Bool?, canWake: Bool? = nil) -> Self {
        var state = Self()
        state.features = [.keys, .volume]
        if powerOn != nil { state.features.insert(.power) }
        state.powerOn = powerOn
        state.canWake = canWake
        state.started = true
        return state
    }

    mutating func updateSamsungAudio(level: Int?, maximum: Int?, muted: Bool?) {
        volumeLevel = level
        volumeMax = level == nil ? nil : maximum
        isMuted = muted
    }

    mutating func receive(_ message: Message) throws -> Data? {
        if let volume = try message.child(50) {
            // Chromecast in fixed mode omits both the range and mute state.
            // Other receivers may still support keys, so treat this as a hint only.
            volumeUnavailable = volume.numbers[4] == 1 && volume.numbers[6] == nil &&
                volume.numbers[7] == nil && volume.numbers[8] == nil
            isMuted = volumeUnavailable ? nil : (volume.numbers[8] ?? 0) != 0
            let value = volume.numbers[7] ?? 0
            if let maximum = volume.numbers[6], maximum > 0, (0...maximum).contains(value) {
                volumeLevel = value
                volumeMax = maximum
            } else {
                volumeLevel = nil
                volumeMax = nil
            }
        }
        if let configure = try message.child(1) {
            features = Features(rawValue: configure.numbers[1] ?? 0).intersection(.supported)
            guard features.contains(.keys) else { throw RemoteError.unsupported }
            let device = try? configure.child(2)
            let vendor = device?.fields[2].map { String(decoding: $0, as: UTF8.self).lowercased() }
            sony = vendor.flatMap { $0.isEmpty ? nil : $0 == "sony" || $0 == "sony corporation" }
            needsWakeToggle = sony == true && device?.fields[1] == Data("BRAVIA 4K 2015".utf8)
            let info = Wire.number(3, 1) + Wire.string(4, "1") + Wire.string(5, "atvremote") + Wire.string(6, "1.0.0")
            return Wire.bytes(1, Wire.number(1, features.rawValue) + Wire.bytes(2, info))
        }
        if message.fields[2] != nil {
            return Wire.bytes(2, Wire.number(1, features.rawValue))
        }
        if let ping = try message.child(8) {
            return Wire.bytes(9, Wire.number(1, ping.numbers[1] ?? 0))
        }
        if let inject = try message.child(20) {
            let info = try inject.child(1)
            if let data = info?.fields[12] {
                let next = String(data: data, encoding: .utf8)
                if next != appPackage { keyboardRequest = 0 }
                appPackage = next
            }
            focusedIME = info?.numbers[1]
            focusedField = try inject.child(2)?.numbers[1]
            batchCounters = (0, 0)
        }
        if let status = try message.child(22)?.child(2) {
            focusedField = status.numbers[1] ?? 0
            if features.contains(.ime) {
                keyboardSequence &+= 1
                keyboardRequest = keyboardSequence
            }
        }
        if let batch = try message.child(21) {
            batchCounters = (batch.numbers[1] ?? 0, batch.numbers[2] ?? 0)
        }
        // RemoteStart is also the wake/sleep report. An empty protobuf
        // message encodes false. The control socket stays ready in standby.
        if let report = try message.child(40), features.contains(.keys) {
            started = true
            if features.contains(.power) {
                // Only the empty payload is an implicit false. An unrecognized
                // payload must not authorize a power toggle.
                switch report.numbers[1] {
                case 0: powerOn = false
                case 1: powerOn = true
                default: powerOn = message.fields[40]?.isEmpty == true ? false : nil
                }
            }
        }
        return nil
    }

    func text(_ value: String) -> Data {
        let cursor = value.utf16.count
        let text = Wire.number(1, cursor) + Wire.number(2, cursor) + Wire.string(3, value)
        let edit = Wire.number(1, 1) + Wire.bytes(2, text)
        let counters = Wire.number(1, focusedIME ?? batchCounters.ime)
            + Wire.number(2, focusedField ?? batchCounters.field)
        return Wire.bytes(21, counters + Wire.bytes(3, edit))
    }

    static func launch(_ url: String) -> Data {
        Wire.bytes(90, Wire.string(1, url))
    }
}
