internal import HTTPDeflate

/// Incremental RFC 1952 (`gzip`) / RFC 1950 + RFC 1951 (`deflate`) response-body decoder with a strict output ceiling (CWE-409).
struct GzipStreamDecoder {
    enum Coding: Sendable, Equatable {
        case gzip
        case deflate
    }

    private enum DeflateFormat {
        case undecided
        case zlib
        case raw
    }

    private let coding: Coding
    private let limit: Int
    private var gzip = GzipInflator()
    private var zlib = ZlibInflator()
    private var raw = Inflator()
    private var deflateFormat: DeflateFormat = .undecided
    private var totalOutput = 0
    private var sawInput = false
    private var memberFinished = false

    init(coding: Coding, limit: Int = 64 * 1_024 * 1_024) {
        self.coding = coding
        self.limit = max(1, limit)
    }

    /// Parses a `Content-Encoding` header value into a supported streaming coding, `nil` for identity, or throws on unsupported codings.
    static func coding(for header: String?) throws(HTTPTransportError) -> Coding? {
        guard let header else { return nil }
        let tokens = header.split(separator: ",")
            .map { trimASCIIWhitespace($0).lowercased() }
            .filter { !$0.isEmpty && $0 != "identity" }
        guard !tokens.isEmpty else { return nil }
        guard tokens.count == 1 else {
            throw .failed("unsupported stacked content-encoding")
        }
        switch tokens[0] {
            case "gzip", "x-gzip": return .gzip
            case "deflate": return .deflate
            default: throw .failed("unsupported content-encoding")
        }
    }

    /// Feeds a compressed chunk and returns any newly inflated bytes, enforcing `limit`.
    mutating func feed(_ chunk: [UInt8]) throws(HTTPTransportError) -> [UInt8] {
        guard !chunk.isEmpty else { return [] }
        if coding == .deflate, deflateFormat == .undecided {
            return try feedInitialDeflate(chunk)
        }
        sawInput = true
        return try pump(chunk)
    }

    /// Verifies that the compressed stream terminated cleanly (CRC-32/ISIZE or Adler-32 verified).
    func finish() throws(HTTPTransportError) {
        if sawInput, !memberFinished {
            throw .interrupted("truncated \(coding) stream")
        }
    }

    private mutating func feedInitialDeflate(_ chunk: [UInt8]) throws(HTTPTransportError) -> [UInt8] {
        var attempt = self
        attempt.deflateFormat = .zlib
        attempt.sawInput = true
        do {
            let output = try attempt.pump(chunk)
            self = attempt
            return output
        } catch let error where error == .bodyTooLarge(limit: limit) {
            throw error
        } catch {
            deflateFormat = .raw
            sawInput = true
            return try pump(chunk)
        }
    }

    private mutating func pump(_ chunk: [UInt8]) throws(HTTPTransportError) -> [UInt8] {
        var index = 0
        var produced: [UInt8] = []
        let chunkSize = 16_384
        var needsDrain = false
        while index < chunk.count || needsDrain {
            if memberFinished {
                guard coding == .gzip else {
                    throw .interrupted("trailing bytes after deflate stream")
                }
                gzip = GzipInflator()
                memberFinished = false
            }
            let remaining = max(0, limit - totalOutput)
            let stepCapacity = min(chunkSize, remaining)
            let startIndex = index
            let (stepOut, progress) = try step(chunk, index: &index, capacity: stepCapacity)
            if !stepOut.isEmpty {
                totalOutput += stepOut.count
                produced.append(contentsOf: stepOut)
            }
            needsDrain = try handle(
                progress: progress,
                producedCount: stepOut.count,
                advanced: index > startIndex,
                atEnd: index >= chunk.count
            )
        }
        return produced
    }

    private mutating func step(
        _ chunk: [UInt8],
        index: inout Int,
        capacity: Int
    ) throws(HTTPTransportError) -> (bytes: [UInt8], progress: CodecProgress) {
        var stepResult: Result<CodecProgress, InflateError> = .success(.needsInput)
        let stepOut = [UInt8](unsafeUninitializedCapacity: capacity) { outBuf, initializedCount in
            var outputSpan = unsafe OutputSpan(buffer: outBuf, initializedCount: 0)
            chunk.withUnsafeBufferPointer { inBuf in
                let inputSpan = unsafe inBuf.span
                do throws(InflateError) {
                    let progress: CodecProgress
                    switch coding {
                        case .gzip: progress = try gzip.run(input: inputSpan, from: &index, into: &outputSpan)
                        case .deflate:
                            if deflateFormat == .raw {
                                progress = try raw.run(input: inputSpan, from: &index, into: &outputSpan)
                            } else {
                                progress = try zlib.run(input: inputSpan, from: &index, into: &outputSpan)
                            }
                    }
                    stepResult = .success(progress)
                } catch {
                    stepResult = .failure(error)
                }
            }
            initializedCount = unsafe outputSpan.finalize(for: outBuf)
        }
        switch stepResult {
            case .success(let progress): return (stepOut, progress)
            case .failure: throw .interrupted("corrupt \(coding) stream")
        }
    }

    private mutating func handle(
        progress: CodecProgress,
        producedCount: Int,
        advanced: Bool,
        atEnd: Bool
    ) throws(HTTPTransportError) -> Bool {
        switch progress {
            case .finished:
                memberFinished = true
                return false
            case .needsOutput:
                if totalOutput >= limit { throw .bodyTooLarge(limit: limit) }
                if producedCount == 0, !advanced { throw .interrupted("stalled \(coding) stream") }
                return true
            case .needsInput:
                if !atEnd, producedCount == 0, !advanced { throw .interrupted("stalled \(coding) stream") }
                return false
        }
    }

    private static func trimASCIIWhitespace(_ text: Substring) -> Substring {
        var slice = text
        while let first = slice.first, first == " " || first == "\t" { slice = slice.dropFirst() }
        while let last = slice.last, last == " " || last == "\t" { slice = slice.dropLast() }
        return slice
    }
}
