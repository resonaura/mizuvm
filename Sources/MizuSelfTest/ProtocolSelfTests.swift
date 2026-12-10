import Darwin
import Foundation
import MizuCore

extension MizuSelfTestRunner {
    static func bindUnixServer(at sockPath: String) throws -> Int32 {
        try? FileManager.default.removeItem(atPath: sockPath)
        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        try assertTrue(serverFd >= 0, "socket failed")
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
        try assertEq(bindRes, 0, "bind failed")
        try assertEq(Darwin.listen(serverFd, 1), 0, "listen failed")
        return serverFd
    }

    static func testLiveUnixSocketQmp() async throws {
        let sockPath = "/tmp/mizuvm-qmp-self-\(getpid()).sock"
        defer { try? FileManager.default.removeItem(atPath: sockPath) }
        let serverFd = try bindUnixServer(at: sockPath)

        let serverTask = Task.detached { () -> [String] in
            defer { Darwin.close(serverFd) }
            let clientFd = Darwin.accept(serverFd, nil, nil)
            guard clientFd >= 0 else { return [] }
            defer { Darwin.close(clientFd) }

            let greeting = "{\"QMP\": {\"version\": {\"qemu\": {\"major\": 9}}}}\n"
            _ = greeting.withCString { Darwin.write(clientFd, $0, strlen($0)) }

            var received: [String] = []
            for _ in 0..<2 {
                var line = Data()
                var b: UInt8 = 0
                while Darwin.read(clientFd, &b, 1) == 1 {
                    if b == 0x0A { break }
                    line.append(b)
                }
                if let s = String(data: line, encoding: .utf8) {
                    received.append(s)
                }
                let reply = "{\"return\": {}}\n"
                _ = reply.withCString { Darwin.write(clientFd, $0, strlen($0)) }
            }
            return received
        }

        try QmpClient(socketPath: sockPath, timeoutSeconds: 3).powerdown()
        let seen = await serverTask.value
        try assertEq(seen.count, 2)
        try assertTrue(seen[0].contains("qmp_capabilities"), "missing qmp_capabilities")
        try assertTrue(seen[1].contains("system_powerdown"), "missing system_powerdown")
    }

    static func testNativeWindowVncArgs() throws {
        guard let preset = VMPreset.all.first(where: { $0.id == "win95" }) else {
            throw AssertionFailure(description: "Missing win95 preset")
        }
        var config = preset.makeConfig("Windows 95", "/tmp/win95.qcow2", nil)
        config.displayMode = .nativeWindow
        let spec = try QemuArgBuilder().build(
            config: config,
            qmpSocketPath: "/tmp/test-w95.sock",
            vncSocketPath: "/tmp/test-w95.vnc",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        try assertEq(spec.vncSocketPath, "/tmp/test-w95.vnc")
        try assertTrue(spec.arguments.contains("none"), "expected -display none")
        try assertTrue(spec.arguments.contains("unix:/tmp/test-w95.vnc"), "expected -vnc unix socket")
        try assertTrue(!spec.arguments.contains("cocoa"), "should not pass cocoa in native window mode")
    }

    static func testRfbWireAndKeys() throws {
        let a = KeyCodeMap.map(macKeyCode: 0x00)
        try assertEq(a?.xtScancode, 0x1E)
        let up = KeyCodeMap.map(macKeyCode: 0x7E)
        try assertEq(up?.xtScancode, 0xC8)
        let extKey = RfbWire.encodeQemuExtendedKeyEvent(down: true, keysym: 0x61, xtScancode: 0x1E)
        try assertEq(extKey, [255, 0, 0, 1, 0, 0, 0, 0x61, 0, 0, 0, 0x1E])
        let resize = RfbWire.encodeSetDesktopSize(width: 1280, height: 800)
        try assertEq(resize.count, 24)
        try assertEq(resize[0], 251)
        let rel = RfbWire.encodeRelativePointerEvent(dx: -12, dy: 9, buttonMask: 0x01)
        try assertEq(rel.count, 6)
        try assertEq(rel[0], 5)
        try assertEq(rel[1], 1)
        try assertEq(RfbWire.readU16(rel, at: 2), UInt16(0x7FFF - 12))
        try assertEq(RfbWire.readU16(rel, at: 4), UInt16(0x7FFF + 9))
        let alpha = RfbWire.decodeAlphaCursorBGRA([200, 100, 50, 128, 0, 0, 0, 0], width: 2, height: 1)
        try assertTrue(!alpha.isHidden, "alpha cursor should be visible")
        try assertEq(alpha.pixels.count, 8)
        try assertEq(alpha.pixels[3], 128)
        let rich = RfbWire.decodeRichCursorBGRA(pixels: [10, 20, 30, 0, 40, 50, 60, 0], mask: [0b1000_0000], width: 2, height: 1)
        try assertTrue(!rich.isHidden, "rich cursor should be visible")
        try assertEq(rich.pixels[3], 255)
        try assertEq(rich.pixels[7], 0)
    }

    static func testLiveRfbLoopback() async throws {
        let sockPath = "/tmp/mizuvm-rfb-self-\(getpid()).vnc"
        defer { try? FileManager.default.removeItem(atPath: sockPath) }
        let serverFd = try bindUnixServer(at: sockPath)

        let serverTask = Task.detached {
            defer { Darwin.close(serverFd) }
            let cfd = Darwin.accept(serverFd, nil, nil)
            guard cfd >= 0 else { return }
            defer { Darwin.close(cfd) }

            func send(_ data: [UInt8]) { _ = data.withUnsafeBytes { Darwin.write(cfd, $0.baseAddress!, data.count) } }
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
            send([1, 1])
            recvExact(1)
            send([0, 0, 0, 0])
            recvExact(1)
            var serverInit: [UInt8] = [0, 4, 0, 4]
            serverInit.append(contentsOf: [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0])
            serverInit.append(contentsOf: [0, 0, 0, 4, 0x54, 0x65, 0x73, 0x74])
            send(serverInit)
            recvExact(20)
            recvExact(40)
            recvExact(10)
            var fbu: [UInt8] = [0, 0, 0, 3]
            fbu.append(contentsOf: [0, 0, 0, 0, 0, 4, 0, 4, 0xFF, 0xFF, 0xFE, 0xFF]) // enc=-257, rx=0
            fbu.append(contentsOf: [0, 1, 0, 1, 0, 2, 0, 2, 0xFF, 0xFF, 0xFE, 0xC6]) // enc=-314, hot=(1,1), 2x2
            fbu.append(contentsOf: [0, 0, 0, 0]) // subencoding = RAW
            for _ in 0..<4 { fbu.append(contentsOf: [0x20, 0x40, 0x80, 0xFF]) }
            fbu.append(contentsOf: [0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0])
            for _ in 0..<4 { fbu.append(contentsOf: [0xFF, 0x80, 0x10, 0x00]) }
            send(fbu)
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        final class FrameBox: @unchecked Sendable {
            private let lock = NSLock()
            var fb: RfbFramebuffer?
            var cursor: RfbCursor?
            var absMode: Bool?
            func set(_ v: RfbFramebuffer) { lock.lock(); fb = v; lock.unlock() }
            func setCursor(_ c: RfbCursor) { lock.lock(); cursor = c; lock.unlock() }
            func setMode(_ a: Bool) { lock.lock(); absMode = a; lock.unlock() }
            func get() -> (RfbFramebuffer?, RfbCursor?, Bool?) { lock.lock(); defer { lock.unlock() }; return (fb, cursor, absMode) }
        }
        let box = FrameBox()
        let client = RfbClient(socketPath: sockPath) { event in
            switch event {
            case .frame(let fb): box.set(fb)
            case .cursorChanged(let c): box.setCursor(c)
            case .pointerModeChanged(let isAbs): box.setMode(isAbs)
            default: break
            }
        }
        client.start(retrySeconds: 3.0)
        for _ in 0..<40 {
            if box.get().0 != nil { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        client.stop()
        await serverTask.value
        let (maybeFb, maybeCursor, absMode) = box.get()
        guard let fb = maybeFb else { throw AssertionFailure(description: "No RFB frame received") }
        guard let cursor = maybeCursor else { throw AssertionFailure(description: "No RFB AlphaCursor received") }
        try assertEq(absMode, false)
        try assertEq(cursor.width, 2)
        try assertEq(cursor.hotX, 1)
        try assertTrue(!cursor.isHidden, "AlphaCursor should be visible")
        try assertEq(fb.width, 4)
        try assertEq(fb.height, 4)
        try assertEq(fb.pixels[0], 0xFF)
        try assertEq(fb.pixels[1], 0x80)
        try assertEq(fb.pixels[2], 0x10)
    }

    static func testQmpReachability() async throws {
        try assertTrue(!QmpClient(socketPath: "/tmp/mizuvm-does-not-exist-\(getpid()).sock", timeoutSeconds: 1).isReachable(), "missing socket must not be reachable")

        let sockPath = "/tmp/mizuvm-reach-\(getpid()).sock"
        defer { try? FileManager.default.removeItem(atPath: sockPath) }
        let serverFd = try bindUnixServer(at: sockPath)

        let serverTask = Task.detached {
            defer { Darwin.close(serverFd) }
            let cfd = Darwin.accept(serverFd, nil, nil)
            guard cfd >= 0 else { return }
            defer { Darwin.close(cfd) }
            let greeting = "{\"QMP\": {\"version\": {\"qemu\": {\"major\": 9}}}}\n"
            _ = greeting.withCString { Darwin.write(cfd, $0, strlen($0)) }
            for _ in 0..<2 {
                var b: UInt8 = 0
                while Darwin.read(cfd, &b, 1) == 1 && b != 0x0A {}
                let reply = "{\"return\": {\"status\": \"running\"}}\n"
                _ = reply.withCString { Darwin.write(cfd, $0, strlen($0)) }
            }
        }

        let reachable = QmpClient(socketPath: sockPath, timeoutSeconds: 2).isReachable()
        await serverTask.value
        try assertTrue(reachable, "live QMP socket should be reachable")
    }

    static func testAttachAndStopAllSync() async throws {
        final class EventBox: @unchecked Sendable {
            private let lock = NSLock()
            var reattachedPid: Int32?
            var exited = false
            func record(_ event: ProcessEvent) {
                lock.lock()
                defer { lock.unlock() }
                switch event.kind {
                case .started(let pid, _, _, let reattached) where reattached:
                    reattachedPid = pid
                case .exited:
                    exited = true
                default:
                    break
                }
            }
            func snapshot() -> (Int32?, Bool) {
                lock.lock()
                defer { lock.unlock() }
                return (reattachedPid, exited)
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        proc.arguments = ["30"]
        try proc.run()
        let pid = proc.processIdentifier
        defer {
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
            proc.waitUntilExit()
        }

        let vmId = UUID()
        let box = EventBox()
        let runner = ProcessRunner { box.record($0) }
        let match = RunningQemuMatch(pid: pid, qmpSocketPath: nil, vncSocketPath: "/tmp/mizuvm-fake-\(getpid()).vnc")
        try assertTrue(match.hasLiveControl, "expected live control when VNC socket present")

        await runner.attachExternal(vmId: vmId, match: match)
        try assertTrue(await runner.isRunning(vmId), "attached process should report running")
        try assertEq(box.snapshot().0, pid)

        runner.stopAllSync(graceSeconds: 1.5)
        proc.waitUntilExit()
        try assertTrue(Darwin.kill(pid, 0) != 0, "stopAllSync should terminate child process")
        runner.stopAllSync(graceSeconds: 0.5)

        for _ in 0..<25 {
            if box.snapshot().1 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try assertTrue(box.snapshot().1, "monitor should emit exited after stopAllSync")
    }
}
