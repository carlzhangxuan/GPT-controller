import Darwin
import XCTest
@testable import GlowCore

final class StripPortTests: XCTestCase {
    // Only the kernel's pseudo-terminal pair is used. No USB devices are opened.
    private final class Pair {
        let master: Int32
        let slave: Int32
        let path: String
        init() throws {
            var a: Int32 = -1
            var b: Int32 = -1
            guard openpty(&a, &b, nil, nil, nil) == 0 else { throw StripPortError.unavailable }
            master = a
            slave = b
            path = String(cString: try XCTUnwrap(ttyname(b)))
        }
        deinit {
            Darwin.close(master)
            Darwin.close(slave)
        }

        func receive(_ count: Int, timeout: Int32 = 500) -> [UInt8] {
            var bytes = [UInt8]()
            while bytes.count < count {
                var item = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
                guard poll(&item, 1, timeout) > 0, item.revents & Int16(POLLIN) != 0 else { break }
                var chunk = [UInt8](repeating: 0, count: count - bytes.count)
                let n = Darwin.read(master, &chunk, count - bytes.count)
                guard n > 0 else { break }
                bytes += chunk.prefix(n)
            }
            return bytes
        }

        func reply(_ packets: [[UInt8]]) -> DispatchGroup {
            let done = DispatchGroup()
            DispatchQueue.global().async(group: done) {
                XCTAssertEqual(self.receive(6), Array("Moni-A".utf8))
                for packet in packets {
                    usleep(3_000)
                    XCTAssertEqual(Darwin.write(self.master, packet, packet.count), packet.count)
                }
            }
            return done
        }
    }

    private var frame: [UInt8] {
        [65, 100, 97, 0, 0, 54] + Array(UInt8(0)...UInt8(161))
    }

    func testFrameRequiresIdentificationAndExactWireFormat() throws {
        let pair = try Pair()
        let port = try StripPort(path: pair.path)
        defer { port.close() }
        XCTAssertThrowsError(try port.send(frame)) { XCTAssertEqual($0 as? StripPortError, .notRecognized) }
        XCTAssertTrue(pair.receive(1, timeout: 20).isEmpty)
        let done = pair.reply([Array("sk0".utf8), Array("124".utf8), [44, 0, 255, 10]])
        try port.identify()
        XCTAssertEqual(done.wait(timeout: .now() + 1), .success)
        try port.identify() // No second handshake after verification.
        var wrongLength = frame
        wrongLength.removeLast()
        var wrongHeader = frame
        wrongHeader[5] = 65
        for invalid in [wrongLength, wrongHeader, frame + [1]] {
            XCTAssertThrowsError(try port.send(invalid)) { XCTAssertEqual($0 as? StripPortError, .invalidFrame) }
        }
        try port.send(frame)
        XCTAssertEqual(pair.receive(168), frame)
        XCTAssertTrue(pair.receive(1, timeout: 20).isEmpty)
    }

    func testNoDelimiterOnlyWhenModelIsTheWholeReply() throws {
        let pair = try Pair()
        let port = try StripPort(path: pair.path)
        defer { port.close() }
        let done = pair.reply([Array("SK0124".utf8)])
        try port.identify()
        XCTAssertEqual(done.wait(timeout: .now() + 1), .success)
        try port.send(frame)
        XCTAssertEqual(pair.receive(168), frame)
    }

    func testWrongModelUnexpectedSuffixAndSilenceNeverEnableOutput() throws {
        for reply in ["SK0127,", "SK01240,", ""] {
            let pair = try Pair()
            let port = try StripPort(path: pair.path)
            defer { port.close() }
            let done = pair.reply(reply.isEmpty ? [] : [Array(reply.utf8)])
            XCTAssertThrowsError(try port.identify()) { XCTAssertEqual($0 as? StripPortError, .notRecognized) }
            XCTAssertEqual(done.wait(timeout: .now() + 1), .success)
            XCTAssertThrowsError(try port.send(frame)) { XCTAssertEqual($0 as? StripPortError, .notRecognized) }
            XCTAssertTrue(pair.receive(1, timeout: 20).isEmpty)
        }
    }

    func testExclusiveRawModeAndRestorationAfterClose() throws {
        let pair = try Pair()
        var before = termios()
        var current = termios()
        XCTAssertEqual(tcgetattr(pair.slave, &before), 0)
        let port = try StripPort(path: pair.path)
        XCTAssertEqual(tcgetattr(pair.slave, &current), 0)
        XCTAssertEqual(cfgetospeed(&current), speed_t(B115200))
        XCTAssertEqual(current.c_cflag & tcflag_t(PARENB | CSTOPB | CRTSCTS | CSIZE), tcflag_t(CS8))
        XCTAssertEqual(current.c_lflag & tcflag_t(ECHO | ICANON), 0)
        XCTAssertEqual(current.c_iflag & tcflag_t(IXON | IXOFF), 0)
        if geteuid() != 0 {
            XCTAssertThrowsError(try StripPort(path: pair.path)) { XCTAssertEqual($0 as? StripPortError, .busy) }
        }
        port.close()
        port.close()
        XCTAssertThrowsError(try port.send(frame)) { XCTAssertEqual($0 as? StripPortError, .unavailable) }
        XCTAssertThrowsError(try port.identify()) { XCTAssertEqual($0 as? StripPortError, .unavailable) }
        XCTAssertEqual(tcgetattr(pair.slave, &current), 0)
        XCTAssertEqual(current.c_iflag, before.c_iflag)
        // Darwin sets the transient PENDIN bit when canonical mode resumes.
        XCTAssertEqual(current.c_lflag & ~tcflag_t(PENDIN), before.c_lflag & ~tcflag_t(PENDIN))
        XCTAssertEqual(current.c_cflag, before.c_cflag)
        XCTAssertEqual(cfgetospeed(&current), cfgetospeed(&before))
        try StripPort(path: pair.path).close()
    }
}
