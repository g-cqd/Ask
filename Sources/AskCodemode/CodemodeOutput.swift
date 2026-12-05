internal import AemiIO
internal import AemiJSONRPC

/// The host's standard output, which carries its messages to the parent through AemiIO's `DescriptorWriter`: one whole
/// message at a time, SIGPIPE turned off on the descriptor so a gone parent fails with an error instead of a signal.
final class CodemodeOutput: JSONRPCSink {
    init() {}

    func write(_ bytes: [UInt8]) async throws {
        do {
            try DescriptorWriter.standardOutput.write(bytes)
        } catch {
            throw CodemodeCallFailure("The parent no longer reads (errno \(error.errno)).")
        }
    }
}
