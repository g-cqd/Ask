internal import AemiJSON
internal import CryptoKit
internal import Darwin
internal import Foundation

/// Streaming zero-full-JSON-decode scanner for ``SessionSummary``, skipping response, tool-result, and compaction lines
/// (99%+ of large session bytes) while falling back to full ``SessionLog/recover(_:limits:)`` only when an actual
/// non-linear branch checkout (`{"type":"leaf"}` jumping away from the latest entry) is present.
extension SessionSummary {
    private static let leafMarker = Array(#""type":"leaf""#.utf8)
    private static let threadMarker = Array(#""type":"thread""#.utf8)
    private static let userMarker = Array(#""kind":"user""#.utf8)
    private static let idPrefix = Array(#"{"id":""#.utf8)
    private static let readBufferSize = 262_144

    private struct RecordProbe: Decodable {
        let type: String
        let version: Int?
        let id: String?
    }

    private struct ThreadProbe: Decodable {
        let type: String
        let id: String
        let event: String
        let title: String?
    }

    private struct UserEntryProbe: Decodable {
        struct Payload: Decodable {
            let kind: String
            let text: String?
        }
        let id: String
        let parent: String?
        let type: String
        let payload: Payload
    }

    private struct FastAccumulator {
        var sawHeader = false
        var sawCheckout = false
        var lastEntryID: String?
        var firstPrompt: String?
        var name: String?
        var prompts = 0
        var isThread = false

        mutating func process(line: ArraySlice<UInt8>) -> Bool {
            guard !line.isEmpty else { return true }
            if !sawHeader { return parseHeader(line) }
            if line.count <= 512, SessionSummary.containsBytes(SessionSummary.leafMarker, in: line),
                let leaf = try? AemiJSON.JSONDecoder().decode(RecordProbe.self, from: Array(line)),
                leaf.type == "leaf"
            {
                if leaf.id != lastEntryID {
                    sawCheckout = true
                    return false
                }
                return true
            }
            if SessionSummary.containsBytes(SessionSummary.threadMarker, in: line),
                let thread = try? AemiJSON.JSONDecoder().decode(ThreadProbe.self, from: Array(line)),
                thread.type == "thread"
            {
                recordThread(thread)
                return true
            }
            if SessionSummary.containsBytes(SessionSummary.userMarker, in: line),
                let entry = try? AemiJSON.JSONDecoder().decode(UserEntryProbe.self, from: Array(line)),
                entry.type == "entry", entry.payload.kind == "user"
            {
                return recordUser(entry)
            }
            if let id = SessionSummary.leadingEntryID(in: line) { lastEntryID = id }
            return true
        }

        private mutating func parseHeader(_ line: ArraySlice<UInt8>) -> Bool {
            guard let header = try? AemiJSON.JSONDecoder().decode(RecordProbe.self, from: Array(line)),
                header.type == "session",
                let version = header.version, version >= 1, version <= SessionLog.formatVersion
            else { return false }
            sawHeader = true
            return true
        }

        private mutating func recordThread(_ thread: ThreadProbe) {
            if thread.event == ThreadRecord.Event.identity.rawValue {
                isThread = true
            } else if thread.event == ThreadRecord.Event.renamed.rawValue,
                thread.id == ThreadRecord.conversation,
                let title = thread.title
            {
                name = title
            }
        }

        private mutating func recordUser(_ entry: UserEntryProbe) -> Bool {
            if entry.parent != lastEntryID {
                sawCheckout = true
                return false
            }
            lastEntryID = entry.id
            if let text = entry.payload.text, let person = PersonPrompt.extract(from: text) {
                if firstPrompt == nil { firstPrompt = SkillInvocation.shown(person) }
                prompts += 1
            }
            return true
        }

        func finish() -> SessionSummary? {
            guard sawHeader, !sawCheckout else { return nil }
            return SessionSummary(
                firstPrompt: firstPrompt,
                name: name,
                prompts: prompts,
                isLocked: false,
                isThread: isThread
            )
        }
    }

    enum FastScanOutcome {
        case resolved(SessionSummary?)
        case fallback
    }

    static func fastScan(path: String, keyring: SessionKeyring?) -> FastScanOutcome {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return .resolved(nil) }
        defer { _ = close(fd) }
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        let firstCount = readChunk(fd: fd, into: &buffer)
        guard firstCount > 0 else { return .resolved(nil) }
        if firstCount >= FrameFormat.magic.count, buffer[..<FrameFormat.magic.count].elementsEqual(FrameFormat.magic) {
            return fastScanFramed(fd: fd, initial: Array(buffer[..<firstCount]), keyring: keyring)
        }
        return fastScanPlainJSONL(fd: fd, buffer: &buffer, firstCount: firstCount)
    }

    private static func fastScanPlainJSONL(fd: Int32, buffer: inout [UInt8], firstCount: Int) -> FastScanOutcome {
        var acc = FastAccumulator()
        var carry: [UInt8] = []
        var count = firstCount
        while count > 0 {
            let chunk = buffer[..<count]
            var start = chunk.startIndex
            while let nl = chunk[start...].firstIndex(of: 0x0A) {
                let kept: Bool
                if carry.isEmpty {
                    kept = acc.process(line: chunk[start ..< nl])
                } else {
                    carry.append(contentsOf: chunk[start ..< nl])
                    kept = acc.process(line: carry[...])
                    carry.removeAll(keepingCapacity: true)
                }
                if !kept { return acc.sawCheckout ? .fallback : .resolved(nil) }
                start = chunk.index(after: nl)
            }
            if start < chunk.endIndex { carry.append(contentsOf: chunk[start...]) }
            count = readChunk(fd: fd, into: &buffer)
        }
        if !carry.isEmpty, !acc.process(line: carry[...]), acc.sawCheckout { return .fallback }
        return .resolved(acc.finish())
    }

    private static func fastScanFramed(fd: Int32, initial: [UInt8], keyring: SessionKeyring?) -> FastScanOutcome {
        guard let header = try? FramedHeader.parse(initial) else { return .fallback }
        var key: FileKey?
        if header.encrypted {
            guard let keyring, let opened = try? keyring.fileKey(envelope: header.envelope) else {
                return .resolved(SessionSummary(locked: ()))
            }
            key = opened
        }
        return streamFramed(fd: fd, initial: initial, key: key?.key)
    }

    private static func streamFramed(fd: Int32, initial: [UInt8], key: SymmetricKey?) -> FastScanOutcome {
        var scanner = FrameScanner(key: key)
        var acc = FastAccumulator()
        var aborted = false
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        do {
            try feedFramed(initial[...], scanner: &scanner, acc: &acc, aborted: &aborted)
            while !aborted {
                let n = readChunk(fd: fd, into: &buffer)
                if n <= 0 { break }
                try feedFramed(buffer[..<n], scanner: &scanner, acc: &acc, aborted: &aborted)
            }
            if aborted { return acc.sawCheckout ? .fallback : .resolved(nil) }
            _ = try scanner.finish()
        } catch { return .fallback }
        return .resolved(acc.finish())
    }

    private static func feedFramed(
        _ slice: ArraySlice<UInt8>,
        scanner: inout FrameScanner,
        acc: inout FastAccumulator,
        aborted: inout Bool
    ) throws(FramedFileError) {
        try scanner.feed(slice) { record in
            guard !aborted, case .bytes(let bytes) = record else { return }
            if !acc.process(line: bytes[...]) { aborted = true }
        }
    }

    private static func leadingEntryID(in line: ArraySlice<UInt8>) -> String? {
        guard line.count > idPrefix.count, line.prefix(idPrefix.count).elementsEqual(idPrefix) else { return nil }
        let start = line.index(line.startIndex, offsetBy: idPrefix.count)
        let cap = line.index(
            start,
            offsetBy: min(SessionTree.maximumIdentifierBytes, line.distance(from: start, to: line.endIndex))
        )
        guard let endQuote = line[start ..< cap].firstIndex(of: 0x22) else { return nil }
        return String(decoding: line[start ..< endQuote], as: UTF8.self)
    }

    private static func readChunk(fd: Int32, into buffer: inout [UInt8]) -> Int {
        buffer.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            while true {
                let n = unsafe read(fd, base, raw.count)
                if n < 0 && errno == EINTR { continue }
                return n
            }
        }
    }

    private static func containsBytes(_ needle: [UInt8], in haystack: ArraySlice<UInt8>) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        return haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { ndl in
                guard let hBase = hay.baseAddress, let nBase = ndl.baseAddress else { return false }
                return unsafe memmem(hBase, hay.count, nBase, ndl.count) != nil
            }
        }
    }
}
