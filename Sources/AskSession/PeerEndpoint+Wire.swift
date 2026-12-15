internal import Darwin

/// Non-blocking 64 KiB `AF_UNIX` framing, `SO_NOSIGPIPE` configuration, and monotonic `poll()` deadlines for `PeerEndpoint`.
extension PeerEndpoint {
    static func configureSocket(_ fd: Int32) {
        var one: Int32 = 1
        _ = unsafe setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var size = socketBufferBytes
        _ = unsafe setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        _ = unsafe setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }

    static func connectUnix(to path: String) -> Int32 {
        let bytes = Array(path.utf8)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (idx, b) in bytes.enumerated() { raw[idx] = b }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &address) { ptr in
            unsafe ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { unsafe Darwin.connect(fd, $0, len) }
        }
        if rc != 0 {
            Darwin.close(fd)
            return -1
        }
        return fd
    }

    static func deadlineAt(milliseconds: Int32) -> UInt64 {
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + UInt64(milliseconds) * 1_000_000
    }

    private static func remainingMilliseconds(until deadline: UInt64) -> Int32? {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        guard deadline > now else { return nil }
        return Int32(Swift.min(UInt64(Int32.max), (deadline - now + 999_999) / 1_000_000))
    }

    static func writeFrame(_ payload: [UInt8], to fd: Int32, deadline: UInt64) -> Bool {
        guard payload.count <= maxFrameBytes else { return false }
        var frame: [UInt8] = []
        frame.reserveCapacity(2 + payload.count)
        frame.append(UInt8((payload.count >> 8) & 0xff))
        frame.append(UInt8(payload.count & 0xff))
        frame.append(contentsOf: payload)
        return transferExact(count: frame.count, fd: fd, event: Int16(POLLOUT), deadline: deadline) { offset in
            frame[offset...].withUnsafeBytes { raw in unsafe Darwin.write(fd, raw.baseAddress, raw.count) }
        }
    }

    static func readFrame(from fd: Int32, deadline: UInt64) -> [UInt8]? {
        guard let header = readExact(2, from: fd, deadline: deadline) else { return nil }
        let length = (Int(header[0]) << 8) | Int(header[1])
        guard length > 0, length <= maxFrameBytes else { return nil }
        return readExact(length, from: fd, deadline: deadline)
    }

    private static func readExact(_ count: Int, from fd: Int32, deadline: UInt64) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: count)
        let ok = transferExact(count: count, fd: fd, event: Int16(POLLIN), deadline: deadline) { offset in
            buffer[offset...].withUnsafeMutableBytes { raw in unsafe Darwin.read(fd, raw.baseAddress, raw.count) }
        }
        return ok ? buffer : nil
    }

    private static func transferExact(
        count: Int,
        fd: Int32,
        event: Int16,
        deadline: UInt64,
        step: (Int) -> Int
    ) -> Bool {
        var offset = 0
        while offset < count {
            guard waitReady(fd, event: event, deadline: deadline) else { return false }
            let moved = step(offset)
            if moved < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                return false
            }
            guard moved > 0 else { return false }
            offset += moved
        }
        return true
    }

    private static func waitReady(_ fd: Int32, event: Int16, deadline: UInt64) -> Bool {
        while let timeout = remainingMilliseconds(until: deadline) {
            var pfd = pollfd(fd: fd, events: event, revents: 0)
            let rc = poll(&pfd, 1, timeout)
            if rc < 0 {
                if errno == EINTR { continue }
                return false
            }
            if rc == 0 { return false }
            if (pfd.revents & Int16(POLLNVAL | POLLERR)) != 0 { return false }
            if (pfd.revents & event) != 0 || (event == Int16(POLLIN) && (pfd.revents & Int16(POLLHUP)) != 0) {
                return true
            }
        }
        return false
    }
}
