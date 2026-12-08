internal import HTTPDeflate

/// Incremental RFC 1952 (`gzip`) / RFC 1950 (`deflate`) response-body decoder with a strict output ceiling (CWE-409).
struct GzipStreamDecoder {
    enum Coding: Sendable, Equatable {
        case gzip
        case deflate
    }

    private let coding: Coding
    private let limit: Int
    private var gzip = GzipInflator()
    private var zlib = ZlibInflator()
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
            throw .interrupted("unsupported stacked content-encoding")
        }
        switch tokens[0] {
            case "gzip", "x-gzip": return .gzip
            case "deflate": return .deflate
            default: throw .interrupted("unsupported content-encoding")
        }
    }

    /// Feeds a compressed chunk and returns any newly inflated bytes, enforcing `limit`.
    mutating func feed(_ chunk: [UInt8]) throws(HTTPTransportError) -> [UInt8] {
        guard !chunk.isEmpty else { return [] }
        sawInput = true
        var index = 0
        var produced: [UInt8] = []
        let chunkSize = 16_384
        while index < chunk.count {
            if memberFinished {
                guard coding == .gzip else {
                    throw .interrupted("trailing bytes after deflate stream")
                }
                gzip = GzipInflator()
                memberFinished = false
            }
            let remaining = limit - totalOutput
            guard remaining > 0 else { throw .bodyTooLarge(limit: limit) }
            let stepCapacity = min(chunkSize, remaining)
            var stepOut: [UInt8] = []
            var stepResult: Result<CodecProgress, InflateError> = .success(.needsInput)
            let startIndex = index
            stepOut.append(addingCapacity: stepCapacity) { outputSpan in
                let inputSpan = chunk.span
                do throws(InflateError) {
                    let progress: CodecProgress =
                        switch coding {
                            case .gzip: try gzip.run(input: inputSpan, from: &index, into: &outputSpan)
                            case .deflate: try zlib.run(input: inputSpan, from: &index, into: &outputSpan)
                        }
                    stepResult = .success(progress)
                } catch {
                    stepResult = .failure(error)
                }
            }
            if !stepOut.isEmpty {
                totalOutput += stepOut.count
                produced.append(contentsOf: stepOut)
            }
            let progress: CodecProgress
            switch stepResult {
                case .success(let value): progress = value
                case .failure: throw .interrupted("corrupt \(coding) stream")
            }
            switch progress {
                case .finished:
                    memberFinished = true
                case .needsOutput:
                    if totalOutput >= limit { throw .bodyTooLarge(limit: limit) }
                    if stepOut.isEmpty, index == startIndex {
                        throw .interrupted("stalled \(coding) stream")
                    }
                case .needsInput:
                    if index == startIndex { break }
            }
        }
        return produced
    }

    /// Verifies that the compressed stream terminated cleanly (CRC-32/ISIZE or Adler-32 verified).
    func finish() throws(HTTPTransportError) {
        if sawInput, !memberFinished {
            throw .interrupted("truncated \(coding) stream")
        }
    }

    private static func trimASCIIWhitespace(_ text: Substring) -> Substring {
        var slice = text
        while let first = slice.first, first == " " || first == "\t" { slice = slice.dropFirst() }
        while let last = slice.last, last == " " || last == "\t" { slice = slice.dropLast() }
        return slice
    }
}
