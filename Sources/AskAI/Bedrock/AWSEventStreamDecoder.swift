/// Incremental parser for AWS EventStream binary framing (`application/vnd.amazon.eventstream`)
/// used by Amazon Bedrock `ConverseStream`.
///
/// Enforces a 4 MiB per-frame ceiling and CRC32 prelude + message checksums so corrupted or hostile
/// streams fail closed rather than exhausting memory.
public struct AWSEventStreamDecoder: Sendable {
    public struct Message: Sendable, Equatable {
        public let headers: [String: String]
        public let payload: [UInt8]
    }

    public enum Failure: Error, Equatable {
        case invalidFrame(String)
        case crcMismatch
    }

    private static let maxFrameBytes = 4 << 20
    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ chunk: [UInt8]) throws(Failure) -> [Message] {
        buffer.append(contentsOf: chunk)
        var messages: [Message] = []
        while buffer.count >= 12 {
            let totalLength = Int(readUInt32BE(at: 0))
            let headersLength = Int(readUInt32BE(at: 4))
            let preludeCRC = readUInt32BE(at: 8)
            guard totalLength >= 16, totalLength <= Self.maxFrameBytes,
                headersLength <= totalLength - 16
            else { throw .invalidFrame("frame size out of bounds") }
            guard Self.crc32(Array(buffer[0 ..< 8])) == preludeCRC else { throw .crcMismatch }
            guard buffer.count >= totalLength else { break }

            let messageCRC = readUInt32BE(at: totalLength - 4)
            guard Self.crc32(Array(buffer[0 ..< (totalLength - 4)])) == messageCRC else { throw .crcMismatch }

            let headers = try Self.parseHeaders(Array(buffer[12 ..< (12 + headersLength)]))
            let payloadStart = 12 + headersLength
            let payloadEnd = totalLength - 4
            let payload = Array(buffer[payloadStart ..< payloadEnd])
            messages.append(Message(headers: headers, payload: payload))
            buffer.removeFirst(totalLength)
        }
        return messages
    }

    /// Encodes a single EventStream binary frame (used for deterministic local replay tests).
    public static func encode(headers: [(String, String)], payload: [UInt8]) -> [UInt8] {
        var headerBytes: [UInt8] = []
        for (name, value) in headers {
            let nameBytes = Array(name.utf8)
            let valueBytes = Array(value.utf8)
            headerBytes.append(UInt8(nameBytes.count))
            headerBytes.append(contentsOf: nameBytes)
            headerBytes.append(7)  // string type
            headerBytes.append(UInt8((valueBytes.count >> 8) & 0xFF))
            headerBytes.append(UInt8(valueBytes.count & 0xFF))
            headerBytes.append(contentsOf: valueBytes)
        }
        let total = UInt32(16 + headerBytes.count + payload.count)
        let hLen = UInt32(headerBytes.count)
        var frame: [UInt8] = []
        appendUInt32BE(total, to: &frame)
        appendUInt32BE(hLen, to: &frame)
        let preludeCRC = crc32(frame)
        appendUInt32BE(preludeCRC, to: &frame)
        frame.append(contentsOf: headerBytes)
        frame.append(contentsOf: payload)
        let msgCRC = crc32(frame)
        appendUInt32BE(msgCRC, to: &frame)
        return frame
    }

    private func readUInt32BE(at index: Int) -> UInt32 {
        (UInt32(buffer[index]) << 24)
            | (UInt32(buffer[index + 1]) << 16)
            | (UInt32(buffer[index + 2]) << 8)
            | UInt32(buffer[index + 3])
    }

    private static func appendUInt32BE(_ v: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8((v >> 24) & 0xFF))
        bytes.append(UInt8((v >> 16) & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
        bytes.append(UInt8(v & 0xFF))
    }

    private static func parseHeaders(_ bytes: [UInt8]) throws(Failure) -> [String: String] {
        var out: [String: String] = [:]
        var i = 0
        while i < bytes.count {
            let nameLen = Int(bytes[i])
            i += 1
            guard i + nameLen + 1 <= bytes.count else { throw .invalidFrame("truncated header name") }
            let name = String(decoding: bytes[i ..< (i + nameLen)], as: UTF8.self)
            i += nameLen
            let type = bytes[i]
            i += 1
            switch type {
                case 0, 1: break  // bool true/false (0 bytes)
                case 2: i += 1
                case 3: i += 2
                case 4: i += 4
                case 5, 8: i += 8
                case 9: i += 16
                case 6, 7:
                    guard i + 2 <= bytes.count else { throw .invalidFrame("truncated string length") }
                    let vLen = (Int(bytes[i]) << 8) | Int(bytes[i + 1])
                    i += 2
                    guard i + vLen <= bytes.count else { throw .invalidFrame("truncated string value") }
                    if type == 7 { out[name] = String(decoding: bytes[i ..< (i + vLen)], as: UTF8.self) }
                    i += vLen
                default:
                    throw .invalidFrame("unsupported eventstream header type \(type)")
            }
            guard i <= bytes.count else { throw .invalidFrame("header overflow") }
        }
        return out
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0 ..< 8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
