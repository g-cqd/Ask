internal import CryptoKit
internal import Darwin

/// Streaming file I/O for ``SessionSummary`` using hardware `memchr` line framing and O(appended bytes)
/// `lseek` continuation for growing append-only plain JSONL sessions.
extension SessionSummary {
    private static let readBufferSize = 262_144

    enum FastScanOutcome {
        case resolved(SessionSummary?, IncrementalState?)
        case fallback
    }

    static func fastScan(path: String, keyring: SessionKeyring?) -> FastScanOutcome {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return .resolved(nil, nil) }
        defer { _ = close(fd) }
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        let firstCount = readChunk(fd: fd, into: &buffer)
        guard firstCount > 0 else { return .resolved(nil, nil) }
        if firstCount >= FrameFormat.magic.count, buffer[..<FrameFormat.magic.count].elementsEqual(FrameFormat.magic) {
            return fastScanFramed(fd: fd, initial: Array(buffer[..<firstCount]), keyring: keyring)
        }
        var acc = FastAccumulator()
        return fastScanPlainJSONL(fd: fd, buffer: &buffer, firstCount: firstCount, acc: &acc)
    }

    /// Incrementally scans only bytes appended after `offset` in a plain JSONL file whose prior linear state was cached.
    static func fastScanAppended(path: String, fromOffset offset: Int64, resuming state: IncrementalState)
        -> FastScanOutcome
    {
        guard offset > 0 else { return .fallback }
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return .resolved(nil, nil) }
        defer { _ = close(fd) }
        // Confirm the byte immediately before `offset` was a newline so `offset` begins on an exact record boundary.
        var prevByte: UInt8 = 0
        guard lseek(fd, offset - 1, SEEK_SET) == offset - 1,
            unsafe read(fd, &prevByte, 1) == 1,
            prevByte == 0x0A
        else { return .fallback }
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        let firstCount = readChunk(fd: fd, into: &buffer)
        guard firstCount >= 0 else { return .fallback }
        var acc = FastAccumulator(resuming: state)
        if firstCount == 0 {
            let done = acc.finish()
            return .resolved(done?.summary, done?.state)
        }
        return fastScanPlainJSONL(fd: fd, buffer: &buffer, firstCount: firstCount, acc: &acc)
    }

    private static func fastScanPlainJSONL(
        fd: Int32,
        buffer: inout [UInt8],
        firstCount: Int,
        acc: inout FastAccumulator
    ) -> FastScanOutcome {
        var carry: [UInt8] = []
        var count = firstCount
        while count > 0 {
            var start = 0
            while start < count, let nl = findNewline(in: buffer, from: start, count: count) {
                let kept: Bool
                if carry.isEmpty {
                    kept = acc.process(line: buffer[start ..< nl])
                } else {
                    carry.append(contentsOf: buffer[start ..< nl])
                    kept = acc.process(line: carry[...])
                    carry.removeAll(keepingCapacity: true)
                }
                if !kept { return acc.sawCheckout ? .fallback : .resolved(nil, nil) }
                start = nl + 1
            }
            if start < count { carry.append(contentsOf: buffer[start ..< count]) }
            count = readChunk(fd: fd, into: &buffer)
        }
        if !carry.isEmpty, !acc.process(line: carry[...]), acc.sawCheckout { return .fallback }
        let done = acc.finish()
        return .resolved(done?.summary, done?.state)
    }

    private static func fastScanFramed(fd: Int32, initial: [UInt8], keyring: SessionKeyring?) -> FastScanOutcome {
        guard let header = try? FramedHeader.parse(initial) else { return .fallback }
        var key: FileKey?
        if header.encrypted {
            guard let keyring, let opened = try? keyring.fileKey(envelope: header.envelope) else {
                return .resolved(SessionSummary(locked: ()), nil)
            }
            key = opened
        }
        var scanner = FrameScanner(key: key?.key)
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
            if aborted { return acc.sawCheckout ? .fallback : .resolved(nil, nil) }
            _ = try scanner.finish()
        } catch { return .fallback }
        return .resolved(acc.finish()?.summary, nil)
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

    private static func findNewline(in buffer: [UInt8], from start: Int, count: Int) -> Int? {
        buffer.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            let sliceBase = unsafe base.advanced(by: start)
            guard let found = unsafe memchr(sliceBase, 0x0A, count - start) else { return nil }
            return unsafe base.distance(to: found)
        }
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

    static func containsBytes(_ needle: [UInt8], in haystack: ArraySlice<UInt8>) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        return haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { ndl in
                guard let hBase = hay.baseAddress, let nBase = ndl.baseAddress else { return false }
                return unsafe memmem(hBase, hay.count, nBase, ndl.count) != nil
            }
        }
    }
}
