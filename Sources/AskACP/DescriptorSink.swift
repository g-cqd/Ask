internal import AemiIO
internal import AemiJSONRPC
internal import System

/// A file descriptor a connection writes its messages to: standard output, when an editor runs ask. Delegates whole,
/// serialized, SIGPIPE-safe writes to AemiIO's `DescriptorWriter`.
final class DescriptorSink: JSONRPCSink {
    private let writer: DescriptorWriter

    init(_ descriptor: FileDescriptor) {
        writer =
            descriptor == .standardOutput
            ? .standardOutput
            : DescriptorWriter(fileDescriptor: descriptor.rawValue)
    }

    func write(_ bytes: [UInt8]) async throws {
        do {
            try writer.write(bytes)
        } catch {
            throw Errno(rawValue: error.errno)
        }
    }
}
