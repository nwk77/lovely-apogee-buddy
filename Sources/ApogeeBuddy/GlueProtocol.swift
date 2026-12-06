import Compression
import Foundation

/// Wire format used by Apogee's ApogeeGlue daemon (reverse-engineered from Apogee Control 2).
///
/// Transport: JUCE InterprocessConnection over localhost TCP — each frame is
/// `[magic u32 LE][length u32 LE][payload]`. A payload holds one or more
/// "ValueTreeSyncProtocol" messages:
/// `[flags|type][size (1/2/4 bytes LE)][crc8(header)][body][crc8(body)]`.
enum GlueProtocol {
    static let ports: [UInt16] = [53435, 61367, 4677, 24110, 36218, 18140, 6414]
    static let frameMagic: UInt32 = 0xF2B4_9E2C
    static let maxFrameSize = 16 << 20

    enum MessageType: UInt8 {
        case getEntireTree = 1
        case setTree = 2
        case setProperty = 3
        case setEntireTree = 6
        case meters = 8
    }

    enum ValueTag: UInt8 {
        case int32 = 1
        case bool = 3
        case double = 4
        case string = 5
    }

    struct Message {
        let type: UInt8
        let body: Data
    }

    // MARK: Encoding

    static func crc8<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = crc & 0x80 != 0 ? (crc << 1) ^ 0x07 : crc << 1 }
        }
        return crc
    }

    static func message(_ type: MessageType, body: Data = Data(), transmit: Bool = false) -> Data {
        var header = Data()
        let flags: UInt8 = transmit ? 0x20 : 0
        switch body.count {
        case ..<0x100:
            header.append(flags | type.rawValue)
            header.append(UInt8(body.count))
        case ..<0x10000:
            header.append(0x40 | flags | type.rawValue)
            header.append(contentsOf: withUnsafeBytes(of: UInt16(body.count).littleEndian, Array.init))
        default:
            header.append(0x80 | flags | type.rawValue)
            header.append(contentsOf: withUnsafeBytes(of: UInt32(body.count).littleEndian, Array.init))
        }
        var out = header
        out.append(crc8(header))
        out.append(body)
        out.append(crc8(body))
        return out
    }

    static func frame(_ payload: Data) -> Data {
        var out = Data()
        out.append(contentsOf: withUnsafeBytes(of: frameMagic.littleEndian, Array.init))
        out.append(contentsOf: withUnsafeBytes(of: UInt32(payload.count).littleEndian, Array.init))
        out.append(payload)
        return out
    }

    static var helloFrame: Data { frame(message(.getEntireTree, transmit: true)) }

    static func setPropertyFrame(path: String, double value: Double) -> Data {
        var body = Data([ValueTag.double.rawValue])
        body.append(contentsOf: withUnsafeBytes(of: propertyIndex(path).littleEndian, Array.init))
        body.append(contentsOf: withUnsafeBytes(of: value.bitPattern.littleEndian, Array.init))
        return frame(message(.setProperty, body: body))
    }

    static func setPropertyFrame(path: String, bool value: Bool) -> Data {
        var body = Data([ValueTag.bool.rawValue])
        body.append(contentsOf: withUnsafeBytes(of: propertyIndex(path).littleEndian, Array.init))
        body.append(value ? 1 : 0)
        return frame(message(.setProperty, body: body))
    }

    static func setPropertyFrame(path: String, string value: String) -> Data {
        var body = Data([ValueTag.string.rawValue])
        body.append(contentsOf: withUnsafeBytes(of: propertyIndex(path).littleEndian, Array.init))
        body.append(contentsOf: Array(value.utf8) + [0])
        return frame(message(.setProperty, body: body))
    }

    /// Properties are addressed by juce::String::hashCode() of their path, e.g. "/dev/<uid>/hwout/hwout1/gain".
    static func propertyIndex(_ path: String) -> UInt32 {
        var hash: UInt32 = 0
        for scalar in path.unicodeScalars { hash = hash &* 31 &+ scalar.value }
        return hash
    }

    // MARK: Decoding

    /// Splits a byte stream into messages; returns nil if the stream is corrupt.
    struct FrameReader {
        private var buffer = Data()

        mutating func append(_ data: Data) -> [Message]? {
            buffer.append(data)
            var messages: [Message] = []
            while buffer.count >= 8 {
                let base = buffer.startIndex
                guard buffer.uint32(at: base) == frameMagic else { return nil }
                let length = Int(buffer.uint32(at: base + 4))
                guard length <= maxFrameSize else { return nil }
                guard buffer.count >= 8 + length else { break }
                let payload = buffer.subdata(in: (base + 8)..<(base + 8 + length))
                buffer.removeSubrange(base..<(base + 8 + length))
                guard let decoded = GlueProtocol.messages(in: payload) else { return nil }
                messages += decoded
            }
            return messages
        }
    }

    static func messages(in payload: Data) -> [Message]? {
        let bytes = [UInt8](payload)
        var offset = 0
        var result: [Message] = []
        while offset < bytes.count {
            let first = bytes[offset]
            let sizeLength: Int
            switch first & 0xC0 {
            case 0x00: sizeLength = 1
            case 0x40: sizeLength = 2
            case 0x80: sizeLength = 4
            default: return nil
            }
            guard offset + 1 + sizeLength < bytes.count else { return nil }
            var size = 0
            for i in 0..<sizeLength { size |= Int(bytes[offset + 1 + i]) << (8 * i) }
            let headerEnd = offset + 1 + sizeLength
            let bodyStart = headerEnd + 1
            guard bodyStart + size < bytes.count,
                  bytes[headerEnd] == crc8(bytes[offset..<headerEnd]),
                  bytes[bodyStart + size] == crc8(bytes[bodyStart..<(bodyStart + size)])
            else { return nil }
            result.append(Message(type: first & 0x1F, body: Data(bytes[bodyStart..<(bodyStart + size)])))
            offset = bodyStart + size + 1
        }
        return result
    }

    enum Value: Equatable {
        case int(Int64), bool(Bool), double(Double), string(String), other

        var double: Double? {
            switch self {
            case .double(let v): return v
            case .int(let v): return Double(v)
            default: return nil
            }
        }

        var bool: Bool? {
            switch self {
            case .bool(let v): return v
            case .int(let v): return v != 0
            default: return nil
            }
        }

        var string: String? { if case .string(let s) = self { return s } else { return nil } }
    }

    /// Decodes a setProperty body: `[tag][index u32 LE][value]`.
    static func propertyUpdate(_ body: Data) -> (index: UInt32, value: Value)? {
        let bytes = [UInt8](body)
        guard bytes.count >= 5 else { return nil }
        let index = UInt32(bytes[1]) | UInt32(bytes[2]) << 8 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 24
        let raw = bytes[5...]
        switch ValueTag(rawValue: bytes[0]) {
        case .double where raw.count >= 8:
            let bits = raw.prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
            return (index, .double(Double(bitPattern: bits)))
        case .bool where raw.count >= 1:
            return (index, .bool(raw.first != 0))
        case .int32 where raw.count >= 4:
            let bits = raw.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
            return (index, .int(Int64(Int32(bitPattern: bits))))
        case .string:
            return (index, .string(String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)))
        default:
            return (index, .other)
        }
    }

    // MARK: Meter wake-up

    /// ApogeeGlue only starts streaming meter data once Apogee Control 2 has registered under `/Apps` and selected
    /// the device (observed: a freshly started Glue, e.g. after a reboot, sends no meters until then; once
    /// started the stream stays on until Glue restarts, even after Control 2 quits). Glue matches the app by name,
    /// so this registers a minimal "Apogee Control 2" subtree; it disappears when the connection closes.
    static let controlAppName = "Apogee Control 2"

    static func controlRegistrationFrames(deviceUID: String, pid: Int32) -> [Data] {
        let path = "/Apps/\(controlAppName)"
        let app = Node(type: controlAppName, properties: [
            "pid": .int(Int64(pid)),
            "version": .int(70967),
            "treeVersion": .int(2),
            "shouldQuit": .bool(false),
            "appFilePath": .string("/Applications/\(controlAppName).app"),
            "selectedDevice": .string(""),
            "selectedMixer": .string("0"),
            "showMixer": .bool(true),
            "hostIsControl": .bool(true),
            "numberOfVisibleChannels": .int(0),
            "forceCrash": .bool(false),
        ], children: [])
        var body = Data(Array(path.utf8) + [0])
        body.append(zlibStored(encode(app)))
        return [
            frame(message(.setTree, body: body, transmit: true)),
            setPropertyFrame(path: "\(path)/selectedDevice", string: deviceUID),
        ]
    }

    // MARK: ValueTree encoding (inverse of `tree(fromZlib:)`)

    static func encode(_ node: Node) -> Data {
        var out = Data(Array(node.type.utf8) + [0])
        out.append(compressedInt(node.properties.count))
        for (name, value) in node.properties.sorted(by: { $0.key < $1.key }) {
            out.append(contentsOf: Array(name.utf8) + [0])
            let encoded = variant(value)
            out.append(compressedInt(encoded.count))
            out.append(encoded)
        }
        out.append(compressedInt(node.children.count))
        for child in node.children { out.append(encode(child)) }
        return out
    }

    private static func compressedInt(_ n: Int) -> Data {
        guard n > 0 else { return Data([0]) }
        var bytes: [UInt8] = []
        var rest = n
        while rest > 0 { bytes.append(UInt8(rest & 0xFF)); rest >>= 8 }
        return Data([UInt8(bytes.count)] + bytes)
    }

    private static func variant(_ value: Value) -> Data {
        func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
        switch value {
        case .int(let i): return Data([ValueTag.int32.rawValue] + le(Int32(truncatingIfNeeded: i)))
        case .bool(let b): return Data([b ? 2 : 3])
        case .double(let d): return Data([ValueTag.double.rawValue] + le(d.bitPattern))
        case .string(let s): return Data([ValueTag.string.rawValue] + Array(s.utf8) + [0])
        case .other: return Data()
        }
    }

    static func zlibForTesting(_ node: Node) -> Data { zlibStored(encode(node)) }

    /// A valid zlib stream made of uncompressed ("stored") deflate blocks; plenty for the small trees sent here.
    private static func zlibStored(_ data: Data) -> Data {
        var out = Data([0x78, 0x01])
        let bytes = [UInt8](data)
        var offset = 0
        repeat {
            let count = min(bytes.count - offset, 0xFFFF)
            let isLast = offset + count >= bytes.count
            out.append(isLast ? 1 : 0)
            out.append(contentsOf: [UInt8(count & 0xFF), UInt8(count >> 8), UInt8(~count & 0xFF), UInt8((~count >> 8) & 0xFF)])
            out.append(contentsOf: bytes[offset..<(offset + count)])
            offset += count
        } while offset < bytes.count
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        out.append(contentsOf: [UInt8(b >> 8), UInt8(b & 0xFF), UInt8(a >> 8), UInt8(a & 0xFF)])
        return out
    }

    // MARK: Input analog level

    /// What an analog input is set up for, from the per-input `analogRefLevel` property
    /// (observed on a Duet 3 while switching Control 2's Analog Level: 1 Mic, 2 +4 dBu, 3 -10 dBV, 4 Instrument).
    enum InputKind: Equatable {
        case mic, instrument, line, unknown

        init(analogRefLevel: Int) {
            switch analogRefLevel {
            case 1: self = .mic
            case 2, 3: self = .line
            case 4: self = .instrument
            default: self = .unknown
            }
        }
    }

    // MARK: Meters

    /// Meter messages are `<device uid>\0` followed by little-endian Float32 triples `[0, a, b]` (dB; -inf = silence).
    /// Observed on a Duet 3: triples 4/5 are IN 1/IN 2; 8/9 and 10/11 are the L/R signals feeding the speaker
    /// (hwout0) and headphone (hwout1) outputs. Output meters are pre-fader: unaffected by output gain or mute.
    static let inputMeterTriples = [4, 5]
    static let outputMeterTriples = [[8, 9], [10, 11]]

    struct StereoLevel: Equatable {
        var left: Float
        var right: Float
    }

    struct MeterFrame: Equatable {
        /// IN 1, IN 2 in dBFS.
        var inputs: [Float]
        /// Main, HP left/right in dBFS, pre-fader; empty if the message is too short.
        var outputs: [StereoLevel]
    }

    static func meterLevels(_ body: Data, deviceUID: String) -> MeterFrame? {
        let bytes = [UInt8](body)
        guard let end = bytes.firstIndex(of: 0), String(decoding: bytes[..<end], as: UTF8.self) == deviceUID else { return nil }
        let floatCount = (bytes.count - end - 1) / 4
        func has(_ triple: Int) -> Bool { floatCount >= triple * 3 + 2 }
        func level(_ triple: Int) -> Float {
            let offset = end + 1 + (triple * 3 + 1) * 4
            let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
            return Float(bitPattern: bits)
        }
        guard inputMeterTriples.allSatisfy(has) else { return nil }
        let outputs = outputMeterTriples.flatMap { $0 }.allSatisfy(has)
            ? outputMeterTriples.map { pair in StereoLevel(left: level(pair[0]), right: level(pair[1])) }
            : []
        return MeterFrame(inputs: inputMeterTriples.map(level), outputs: outputs)
    }

    // MARK: JUCE ValueTree (binary + zlib)

    struct Node {
        var type: String
        var properties: [String: Value]
        var children: [Node]

        func child(_ type: String) -> Node? { children.first { $0.type == type } }
    }

    static func tree(fromZlib data: Data) -> Node? {
        guard let raw = inflate(zlib: data) else { return nil }
        var reader = TreeReader(bytes: [UInt8](raw))
        return reader.node()
    }

    private struct TreeReader {
        let bytes: [UInt8]
        var offset = 0
        var depth = 0

        mutating func node() -> Node? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 64, let type = cString(), let propertyCount = compressedInt(), propertyCount >= 0 else { return nil }
            var properties: [String: Value] = [:]
            for _ in 0..<propertyCount {
                guard let name = cString(), let value = variant() else { return nil }
                properties[name] = value
            }
            guard let childCount = compressedInt(), childCount >= 0 else { return nil }
            var children: [Node] = []
            for _ in 0..<childCount {
                guard let child = node() else { return nil }
                children.append(child)
            }
            return Node(type: type, properties: properties, children: children)
        }

        private mutating func cString() -> String? {
            guard let end = bytes[offset...].firstIndex(of: 0) else { return nil }
            defer { offset = end + 1 }
            return String(decoding: bytes[offset..<end], as: UTF8.self)
        }

        private mutating func compressedInt() -> Int? {
            guard offset < bytes.count else { return nil }
            let header = bytes[offset]
            let count = Int(header & 0x7F)
            guard count <= 4, offset + 1 + count <= bytes.count else { return nil }
            var value = 0
            for i in 0..<count { value |= Int(bytes[offset + 1 + i]) << (8 * i) }
            offset += 1 + count
            return header & 0x80 != 0 ? -value : value
        }

        private mutating func variant() -> Value? {
            guard let size = compressedInt(), size >= 0, offset + size <= bytes.count else { return nil }
            defer { offset += size }
            guard size > 0 else { return .other }
            let data = bytes[(offset + 1)..<(offset + size)]
            func le(_ n: Int) -> UInt64? {
                guard data.count >= n else { return nil }
                return data.prefix(n).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
            }
            switch bytes[offset] {
            case 1: return le(4).map { .int(Int64(Int32(truncatingIfNeeded: $0))) } ?? .other
            case 2: return .bool(true)
            case 3: return .bool(false)
            case 4: return le(8).map { .double(Double(bitPattern: $0)) } ?? .other
            case 5: return .string(String(decoding: data.prefix { $0 != 0 }, as: UTF8.self))
            case 6: return le(8).map { .int(Int64(bitPattern: $0)) } ?? .other
            default: return .other
            }
        }
    }

    /// Inflates a zlib stream (2-byte header + raw deflate + adler32) using the Compression framework.
    static func inflate(zlib data: Data) -> Data? {
        guard data.count > 6, data[data.startIndex] & 0x0F == 8 else { return nil }
        let deflate = data.subdata(in: (data.startIndex + 2)..<data.endIndex)
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(stream) }
        let chunk = 64 * 1024
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { output.deallocate() }
        var result = Data()
        return deflate.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Data? in
            guard let base = input.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = input.count
            while true {
                stream.pointee.dst_ptr = output
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                result.append(output, count: chunk - stream.pointee.dst_size)
                guard result.count <= maxFrameSize * 4 else { return nil }
                switch status {
                case COMPRESSION_STATUS_END: return result
                case COMPRESSION_STATUS_OK: continue
                default: return nil
                }
            }
        }
    }
}

private extension Data {
    func uint32(at index: Index) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[index + $1]) << (8 * $1) }
    }
}
