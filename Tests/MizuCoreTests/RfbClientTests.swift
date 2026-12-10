import Darwin
import Foundation
import XCTest
@testable import MizuCore

final class RfbClientTests: XCTestCase {
    func testKeyCodeMapping() {
        let a = KeyCodeMap.map(macKeyCode: 0x00)
        XCTAssertEqual(a?.xtScancode, 0x1E)
        XCTAssertEqual(a?.fallbackKeysym, 0x0061)

        let up = KeyCodeMap.map(macKeyCode: 0x7E)
        XCTAssertEqual(up?.xtScancode, 0xC8) // E0 48 -> 0x80 | 0x48
        XCTAssertEqual(up?.fallbackKeysym, 0xFF52)

        let fwdDel = KeyCodeMap.map(macKeyCode: 0x75)
        XCTAssertEqual(fwdDel?.xtScancode, 0xD3) // E0 53 -> 0x80 | 0x53
        XCTAssertEqual(fwdDel?.fallbackKeysym, 0xFFFF)
    }

    func testWireEncoders() {
        let pf = RfbWire.encodeSetPixelFormatBGRA32()
        XCTAssertEqual(pf.count, 20)
        XCTAssertEqual(pf[0], 0)
        XCTAssertEqual(pf[4], 32)  // bpp
        XCTAssertEqual(pf[14], 16) // red shift
        XCTAssertEqual(pf[15], 8)  // green shift
        XCTAssertEqual(pf[16], 0)  // blue shift

        let extKey = RfbWire.encodeQemuExtendedKeyEvent(down: true, keysym: 0x0061, xtScancode: 0x1E)
        XCTAssertEqual(extKey, [255, 0, 0, 1, 0, 0, 0, 0x61, 0, 0, 0, 0x1E])

        let resize = RfbWire.encodeSetDesktopSize(width: 1280, height: 800)
        XCTAssertEqual(resize.count, 24)
        XCTAssertEqual(resize[0], 251)
        XCTAssertEqual(RfbWire.readU16(resize, at: 2), 1280)
        XCTAssertEqual(RfbWire.readU16(resize, at: 4), 800)

        let rel = RfbWire.encodeRelativePointerEvent(dx: -12, dy: 9, buttonMask: 0x01)
        XCTAssertEqual(rel.count, 6)
        XCTAssertEqual(rel[0], 5)
        XCTAssertEqual(rel[1], 1)
        XCTAssertEqual(RfbWire.readU16(rel, at: 2), UInt16(0x7FFF - 12))
        XCTAssertEqual(RfbWire.readU16(rel, at: 4), UInt16(0x7FFF + 9))
    }

    func testLiveLoopbackRfbHandshakeAndFrame() async throws {
        let sockPath = "/tmp/mizuvm-rfb-xc-\(getpid()).vnc"
        try? FileManager.default.removeItem(atPath: sockPath)
        defer { try? FileManager.default.removeItem(atPath: sockPath) }

        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFd, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(sockPath.utf8CString)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dest in
                for i in 0..<bytes.count { dest[i] = bytes[i] }
            }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(Darwin.listen(serverFd, 1), 0)

        let serverTask = Task.detached {
            defer { Darwin.close(serverFd) }
            let cfd = Darwin.accept(serverFd, nil, nil)
            guard cfd >= 0 else { return }
            defer { Darwin.close(cfd) }

            func send(_ data: [UInt8]) {
                _ = data.withUnsafeBytes { Darwin.write(cfd, $0.baseAddress!, data.count) }
            }
            func recvExact(_ n: Int) {
                var buf = [UInt8](repeating: 0, count: n)
                var got = 0
                while got < n {
                    let r = Darwin.read(cfd, &buf[got], n - got)
                    if r <= 0 { break }
                    got += r
                }
            }

            send(Array("RFB 003.008\n".utf8))
            recvExact(12)
            send([1, 1]) // 1 security type: None
            recvExact(1)
            send([0, 0, 0, 0]) // Security OK
            recvExact(1) // ClientInit

            // ServerInit: 4x4, 16-byte PF, name "Test"
            var serverInit: [UInt8] = [0, 4, 0, 4]
            serverInit.append(contentsOf: [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0])
            serverInit.append(contentsOf: [0, 0, 0, 4, 0x54, 0x65, 0x73, 0x74])
            send(serverInit)

            // Read SetPixelFormat (20), SetEncodings (4 + 7*4 = 32), FBUpdateReq (10)
            recvExact(20)
            recvExact(32)
            recvExact(10)

            // Send 2 rects: PointerTypeChange (-257, rx=0 -> relative) + 2x2 raw BGRA rect at (0,0)
            var fbu: [UInt8] = [0, 0, 0, 2] // msg 0, pad, 2 rects
            fbu.append(contentsOf: [0, 0, 0, 0, 0, 4, 0, 4, 0xFF, 0xFF, 0xFE, 0xFF]) // enc=-257, rx=0
            fbu.append(contentsOf: [0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0]) // x=0,y=0,w=2,h=2,enc=0
            for _ in 0..<4 { fbu.append(contentsOf: [0xFF, 0x80, 0x10, 0x00]) }
            send(fbu)
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        let gotFrame = LockedBox<RfbFramebuffer?>(nil)
        let gotAbsMode = LockedBox<Bool?>(nil)
        let client = RfbClient(socketPath: sockPath) { event in
            switch event {
            case .frame(let fb):
                gotFrame.set(fb)
            case .pointerModeChanged(let isAbs):
                gotAbsMode.set(isAbs)
            default:
                break
            }
        }
        client.start(retrySeconds: 3.0)

        for _ in 0..<40 {
            if gotFrame.get() != nil { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        client.stop()
        await serverTask.value

        let fb = try XCTUnwrap(gotFrame.get())
        XCTAssertEqual(gotAbsMode.get(), false)
        XCTAssertEqual(fb.width, 4)
        XCTAssertEqual(fb.height, 4)
        XCTAssertEqual(fb.pixels[0], 0xFF)
        XCTAssertEqual(fb.pixels[1], 0x80)
        XCTAssertEqual(fb.pixels[2], 0x10)
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var val: T
    init(_ v: T) { self.val = v }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return val }
    func set(_ v: T) { lock.lock(); defer { lock.unlock() }; val = v }
}
