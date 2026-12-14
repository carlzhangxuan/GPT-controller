import Darwin
import Dispatch

public enum StripPortError: Error, Equatable {
    case busy, unavailable, notRecognized, invalidFrame, writeFailed
}

/// One serial connection, owned by a single worker queue. The caller resolves
/// the USB device before opening it. CH340 identification alone is insufficient.
public final class StripPort {
    private var fd: Int32
    private var original = termios()
    private var verified = false
    private var lastFrame: UInt64?
    private static let model = Array("SK0124".utf8)
    private static let header: [UInt8] = [0x41, 0x64, 0x61, 0, 0, 54]
    private static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

    public init(path: String) throws {
        // Some tty drivers accept TIOCEXCL but still permit a second open.
        // Also take an advisory lock to serialize cooperating clients.
        fd = Darwin.open(path, O_RDWR | O_CLOEXEC | O_NONBLOCK | O_NOCTTY | O_NOFOLLOW | O_EXLOCK)
        guard fd >= 0 else {
            throw errno == EBUSY || errno == EWOULDBLOCK ? StripPortError.busy : .unavailable
        }
        guard ioctl(fd, TIOCEXCL) == 0 else {
            let failure: StripPortError = errno == EBUSY ? .busy : .unavailable
            Darwin.close(fd)
            fd = -1
            throw failure
        }
        guard tcgetattr(fd, &original) == 0 else {
            _ = ioctl(fd, TIOCNXCL)
            Darwin.close(fd)
            fd = -1
            throw StripPortError.unavailable
        }
        var raw = original
        cfmakeraw(&raw)
        raw.c_cflag = tcflag_t(CLOCAL | CREAD | CS8)
        raw.c_iflag = 0
        raw.c_cc.16 = 1  // VMIN
        raw.c_cc.17 = 0  // VTIME
        guard cfsetspeed(&raw, speed_t(B115200)) == 0, tcsetattr(fd, TCSANOW, &raw) == 0 else {
            close()
            throw StripPortError.unavailable
        }
    }

    public func identify() throws {
        guard fd >= 0 else { throw StripPortError.unavailable }
        if verified { return }
        guard tcflush(fd, TCIFLUSH) == 0 else { throw StripPortError.unavailable }
        try writeAll(Array("Moni-A".utf8))

        // Read only the six-byte model and optional comma. Some replies have
        // private binary data after that delimiter. Never store or log it.
        let deadline = Self.now + 900_000_000
        var matched = 0
        while try ready(Int16(POLLIN), until: deadline) {
            var byte: UInt8 = 0
            let n = Darwin.read(fd, &byte, 1)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n == 1 else { throw StripPortError.unavailable }
            if matched == Self.model.count {
                guard byte == 0x2C else { throw StripPortError.notRecognized }
                break
            }
            if (97...122).contains(byte) { byte -= 32 }
            guard byte == Self.model[matched] else { throw StripPortError.notRecognized }
            matched += 1
        }
        guard matched == Self.model.count else { throw StripPortError.notRecognized }
        verified = true
    }

    public func send(_ bytes: [UInt8]) throws {
        guard fd >= 0 else { throw StripPortError.unavailable }
        guard verified else { throw StripPortError.notRecognized }
        guard bytes.count == 168, bytes.starts(with: Self.header) else { throw StripPortError.invalidFrame }
        // Coalesce rapid slider events in the session by keeping the worker
        // occupied for at least one wire frame between consecutive writes.
        waitForFrame()
        do {
            try writeAll(bytes)
            lastFrame = Self.now
        } catch {
            // The stream may be mid-frame. Never append another frame to it.
            close()
            throw error
        }
    }

    private func ready(_ event: Int16, until deadline: UInt64) throws -> Bool {
        var item = pollfd(fd: fd, events: event, revents: 0)
        while true {
            let now = Self.now
            guard now < deadline else { return false }
            let timeout = Int32((deadline - now + 999_999) / 1_000_000)
            let status = poll(&item, 1, timeout)
            if status < 0 && errno == EINTR { continue }
            if status == 0 { return false }
            guard status > 0, item.revents & Int16(POLLERR | POLLNVAL | POLLHUP) == 0,
                  item.revents & event != 0 else { throw StripPortError.unavailable }
            return true
        }
    }

    private func writeAll(_ bytes: [UInt8]) throws {
        let deadline = Self.now + 200_000_000
        try bytes.withUnsafeBytes { source in
            var offset = 0
            while offset < source.count {
                guard try ready(Int16(POLLOUT), until: deadline) else { throw StripPortError.writeFailed }
                let n = Darwin.write(fd, source.baseAddress!.advanced(by: offset), source.count - offset)
                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard n > 0 else { throw StripPortError.writeFailed }
                offset += n
            }
        }
    }

    private func waitForFrame() {
        // A frame takes 14.6 ms at 115200 8N1. Give a final blackout frame
        // time to leave without waiting indefinitely on an unplugged device.
        if let lastFrame {
            let elapsed = Self.now - lastFrame
            if elapsed < 20_000_000 { usleep(useconds_t((20_000_000 - elapsed) / 1000)) }
        }
    }

    public func close() {
        guard fd >= 0 else { return }
        waitForFrame()
        tcflush(fd, TCIFLUSH)
        tcsetattr(fd, TCSANOW, &original)
        _ = ioctl(fd, TIOCNXCL)
        Darwin.close(fd)
        fd = -1
        verified = false
    }

    deinit { close() }
}
