import Darwin
import Foundation
import MizuCore

struct AssertionFailure: Error, CustomStringConvertible {
    let description: String
}

func assertEq<T: Equatable>(_ lhs: T, _ rhs: T, _ msg: String = "", file: String = #file, line: Int = #line) throws {
    guard lhs == rhs else {
        throw AssertionFailure(description: "\(file):\(line) ASSERT_EQ failed: \(lhs) != \(rhs) \(msg)")
    }
}

func assertTrue(_ cond: Bool, _ msg: String = "", file: String = #file, line: Int = #line) throws {
    guard cond else {
        throw AssertionFailure(description: "\(file):\(line) ASSERT_TRUE failed: \(msg)")
    }
}

@main
struct MizuSelfTestRunner {
    static func main() async {
        let tests: [(String, () async throws -> Void)] = [
            ("QemuArgBuilder Win95 i386 Pentium", testWin95Args),
            ("QemuArgBuilder XP MTTCG + Extra Disk", testXpExtraDriveArgs),
            ("QemuArgBuilder Vista Aero 3D VMVGA + DXVK", testVistaAeroArgs),
            ("QemuArgBuilder Native Display Window VNC + Aero Keymaps", testNativeWindowVncArgs),
            ("QemuArgBuilder Shell Argument Splitting", testShellArgSplitter),
            ("UtmImporter Synthetic Bundle + Live Suspend Sync", testUtmImport),
            ("VMStore JSON Roundtrip Persistence", testVMStoreRoundtrip),
            ("QmpClient Snapshot Table Parser", testParseSnapshots),
            ("QmpClient Live Unix Socket Handshake + Powerdown", testLiveUnixSocketQmp),
            ("KeyCodeMap + RfbWire Protocol Encoders", testRfbWireAndKeys),
            ("RfbClient Live Unix Socket Handshake + BGRA Frame", testLiveRfbLoopback),
            ("QmpClient Reachability Probe (Live vs Missing)", testQmpReachability),
            ("ProcessRunner External Reattach + Sync Shutdown", testAttachAndStopAllSync),
        ]

        var passed = 0
        for (name, body) in tests {
            do {
                try await body()
                print("[PASS] \(name)")
                passed += 1
            } catch {
                fputs("[FAIL] \(name): \(error)\n", stderr)
                exit(1)
            }
        }
        print("\nAll \(passed)/\(tests.count) MizuSelfTest checks PASSED.")
    }

    static func testWin95Args() throws {
        guard let preset = VMPreset.all.first(where: { $0.id == "win95" }) else {
            throw AssertionFailure(description: "Missing win95 preset")
        }
        let config = preset.makeConfig("Windows 95", "/tmp/win95.qcow2", "/tmp/drv.iso")
        let spec = try QemuArgBuilder().build(
            config: config,
            qmpSocketPath: "/tmp/test-w95.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        try assertTrue(spec.executablePath.hasSuffix("qemu-system-i386"), "expected i386 binary")
        try assertTrue(spec.arguments.contains("pentium"), "expected pentium cpu")
        try assertTrue(spec.arguments.contains("tcg,tb-size=256"), "expected 256MB JIT")
        try assertTrue(spec.arguments.contains("cirrus-vga"), "expected cirrus-vga")
        try assertTrue(spec.arguments.contains("sb16,audiodev=snd0"), "expected sb16")
        try assertTrue(spec.arguments.contains("if=none,id=cd0,media=cdrom,readonly=on,file=/tmp/drv.iso"), "expected CD ISO")
    }

    static func testXpExtraDriveArgs() throws {
        guard let preset = VMPreset.all.first(where: { $0.id == "winxp" }) else {
            throw AssertionFailure(description: "Missing winxp preset")
        }
        var config = preset.makeConfig("Windows XP", "/tmp/xp.qcow2", nil)
        config.extraDrives = [VMExtraDrive(path: "/tmp/data.qcow2", bus: .ide, readOnly: false)]
        let spec = try QemuArgBuilder().build(
            config: config,
            qmpSocketPath: "/tmp/test-xp.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        try assertTrue(spec.arguments.contains("tcg,thread=multi,tb-size=256"), "expected MTTCG")
        try assertTrue(spec.arguments.contains("file=/tmp/xp.qcow2,format=qcow2,if=ide,index=0"), "expected primary IDE")
        try assertTrue(spec.arguments.contains("file=/tmp/data.qcow2,format=qcow2,if=ide,index=1"), "expected extra IDE")
        try assertTrue(spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ide.1,unit=0"), "expected cd0")
        try assertTrue(spec.arguments.contains("qemu-vdagent,id=vdagent,name=vdagent,clipboard=on"), "expected clipboard")
    }

    static func testVistaAeroArgs() throws {
        let fm = FileManager.default
        let fakeRoot = "/tmp/mizuvm-fake-aero-\(UUID().uuidString)"
        let binDir = "\(fakeRoot)/runtime/bin"
        let libDir = "\(fakeRoot)/runtime/lib"
        try fm.createDirectory(atPath: binDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: libDir, withIntermediateDirectories: true)
        let fakeQemu = "\(binDir)/qemu-system-x86_64"
        fm.createFile(atPath: fakeQemu, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(atPath: fakeRoot) }

        guard let preset = VMPreset.all.first(where: { $0.id == "vista-aero" }) else {
            throw AssertionFailure(description: "Missing vista-aero preset")
        }
        let config = preset.makeConfig("Vista Aero", "/tmp/vista.qcow2", "/tmp/guest-tools.iso")
        let spec = try QemuArgBuilder().build(
            config: config,
            qmpSocketPath: "/tmp/test-vista.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )
        try assertEq(spec.executablePath, fakeQemu)
        try assertTrue(spec.arguments.contains("pc,vmport=on,hpet=on"), "expected vmport+hpet")
        try assertTrue(spec.arguments.contains("sdl,window-close=off"), "expected sdl display")
        try assertTrue(spec.arguments.contains("vmvga,vgpu=9,debug=off,vgamem_mb=256"), "expected vmvga")
        try assertTrue(spec.arguments.contains("ahci,id=ahci0"), "expected AHCI controller")
        try assertTrue(spec.arguments.contains("ide-hd,drive=hd0,bus=ahci0.0,bootindex=0"), "expected AHCI boot disk")
        try assertTrue(spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ahci0.1"), "expected AHCI CD-ROM")
        try assertTrue(spec.arguments.contains("type=1,manufacturer=VMware,product=VMware Virtual Platform"), "expected VMware SMBIOS")
        try assertEq(spec.environment["VMVGA_LIBDIR"], libDir)
        try assertEq(spec.environment["SDL_RENDER_DRIVER"], "opengl")
        try assertEq(spec.environment["DXVK_MVK_COMPLETION_FENCE"], "1")
    }

    static func testShellArgSplitter() throws {
        let parts = QemuArgBuilder.splitShellArgs(#"-snapshot -smbios "type=1,product=Test PC" -name 'My VM'"#)
        try assertEq(parts, ["-snapshot", "-smbios", "type=1,product=Test PC", "-name", "My VM"])
    }

    static func testUtmImport() throws {
        let fm = FileManager.default
        let bundle = "/tmp/mizuvm-test-\(UUID().uuidString).utm"
        let dataDir = "\(bundle)/Data"
        try fm.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: bundle) }

        fm.createFile(atPath: "\(dataDir)/main.qcow2", contents: Data())
        fm.createFile(atPath: "\(dataDir)/extra.qcow2", contents: Data())
        fm.createFile(atPath: "\(dataDir)/drivers.iso", contents: Data())

        let configDict: [String: Any] = [
            "Information": ["Name": "Windows XP Test", "Icon": "windows-xp"],
            "System": [
                "Architecture": "x86_64", "Target": "pc", "CPU": "default",
                "CPUCount": 2, "ForceMulticore": true, "MemorySize": 1024, "JITCacheSize": 256,
            ],
            "Display": [["Hardware": "qxl-vga"]],
            "Sound": [["Hardware": "AC97"]],
            "Network": [["Hardware": "rtl8139", "MacAddress": "52:54:00:11:22:33"]],
            "Sharing": ["ClipboardSharing": true],
            "QEMU": ["RTCLocalTime": true, "Hypervisor": false],
            "Drive": [
                ["ImageType": "Disk", "Interface": "IDE", "ImageName": "main.qcow2", "ReadOnly": false],
                ["ImageType": "CD", "Interface": "IDE", "ImageName": "drivers.iso", "ReadOnly": true],
                ["ImageType": "Disk", "Interface": "IDE", "ImageName": "extra.qcow2", "ReadOnly": false],
            ],
        ]
        try PropertyListSerialization.data(fromPropertyList: configDict, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: "\(bundle)/config.plist"))
        try PropertyListSerialization.data(fromPropertyList: ["SuspendIdentifier": "ABC-123"], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: "\(bundle)/snapshots.plist"))

        let imported = try UtmImporter().importBundle(at: bundle)
        try assertEq(imported.name, "Windows XP Test")
        try assertEq(imported.osFamily, .windowsXP)
        try assertEq(imported.effectiveIconName, "windows-xp")
        try assertEq(imported.display, .stdVGA)
        try assertEq(imported.extraDrives.count, 1)
        try assertTrue(imported.utmSuspendedWarning, "expected suspended warning")
        try assertTrue(UtmImporter.isBundleSuspended(at: bundle), "expected live suspended == true")

        try PropertyListSerialization.data(fromPropertyList: ["Version": 1], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: "\(bundle)/snapshots.plist"))
        try assertTrue(!UtmImporter.isBundleSuspended(at: bundle), "expected live suspended == false after clear")
    }

    static func testVMStoreRoundtrip() throws {
        let dir = "/tmp/mizuvm-store-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = VMStore(baseDir: dir)
        let vm = VMPreset.all[0].makeConfig("Roundtrip Vista", "/tmp/disk.qcow2", "/tmp/tools.iso")
        try store.saveVMs([vm])
        let loaded = store.loadVMs()
        try assertEq(loaded.count, 1)
        try assertEq(loaded[0].name, "Roundtrip Vista")
        try assertEq(loaded[0].backend, .aero3d)
        try assertEq(loaded[0].cdromISOPath, "/tmp/tools.iso")

        // Verify custom icon import copies into managed iconsDir
        let srcIcon = "\(dir)/sample-icon.png"
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: srcIcon))
        let importedIcon = try store.importCustomIcon(from: srcIcon, for: vm.id)
        try assertTrue(importedIcon.hasPrefix(store.iconsDir), "icon should live in managed iconsDir")
        try assertTrue(FileManager.default.fileExists(atPath: importedIcon), "imported icon should exist")
    }

    static func testParseSnapshots() throws {
        let sample = """
        List of snapshots present on all disks:
        ID        TAG               VM SIZE                DATE     VM CLOCK     ICOUNT
        --        clean-aero       142 MiB 2026-12-09 16:00:12 00:04:19.120
        1         before-dx        76.3 MiB 2026-12-08 23:01:05 00:01:02.000
        """
        let snaps = QmpClient.parseSnapshotsOutput(sample)
        try assertEq(snaps.count, 2)
        try assertEq(snaps[0].tag, "clean-aero")
        try assertEq(snaps[1].tag, "before-dx")
        try assertEq(snaps[1].vmSize, "76.3 MiB")
    }

    static func testLiveUnixSocketQmp() async throws {
        let sockPath = "/tmp/mizuvm-qmp-self-\(getpid()).sock"
        try? FileManager.default.removeItem(atPath: sockPath)
        defer { try? FileManager.default.removeItem(atPath: sockPath) }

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
    }

    static func testLiveRfbLoopback() async throws {
        let sockPath = "/tmp/mizuvm-rfb-self-\(getpid()).vnc"
        try? FileManager.default.removeItem(atPath: sockPath)
        defer { try? FileManager.default.removeItem(atPath: sockPath) }

        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        try assertTrue(serverFd >= 0, "rfb socket failed")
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
        try assertEq(bindRes, 0, "rfb bind failed")
        try assertEq(Darwin.listen(serverFd, 1), 0, "rfb listen failed")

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
            recvExact(28)
            recvExact(10)
            var fbu: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0]
            for _ in 0..<4 { fbu.append(contentsOf: [0xFF, 0x80, 0x10, 0x00]) }
            send(fbu)
            try? await Task.sleep(for: .milliseconds(200))
        }

        final class FrameBox: @unchecked Sendable {
            private let lock = NSLock()
            var fb: RfbFramebuffer?
            func set(_ v: RfbFramebuffer) { lock.lock(); fb = v; lock.unlock() }
            func get() -> RfbFramebuffer? { lock.lock(); defer { lock.unlock() }; return fb }
        }
        let box = FrameBox()
        let client = RfbClient(socketPath: sockPath) { event in
            if case .frame(let fb) = event { box.set(fb) }
        }
        client.start(retrySeconds: 3.0)
        for _ in 0..<40 {
            if box.get() != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        client.stop()
        await serverTask.value
        guard let fb = box.get() else { throw AssertionFailure(description: "No RFB frame received") }
        try assertEq(fb.width, 4)
        try assertEq(fb.height, 4)
        try assertEq(fb.pixels[0], 0xFF)
        try assertEq(fb.pixels[1], 0x80)
        try assertEq(fb.pixels[2], 0x10)
    }

    static func testQmpReachability() async throws {
        try assertTrue(!QmpClient(socketPath: "/tmp/mizuvm-does-not-exist-\(getpid()).sock", timeoutSeconds: 1).isReachable(), "missing socket must not be reachable")

        let sockPath = "/tmp/mizuvm-reach-\(getpid()).sock"
        try? FileManager.default.removeItem(atPath: sockPath)
        defer { try? FileManager.default.removeItem(atPath: sockPath) }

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
        // Calling a second time must be idempotent
        runner.stopAllSync(graceSeconds: 0.5)

        for _ in 0..<25 {
            if box.snapshot().1 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try assertTrue(box.snapshot().1, "monitor should emit exited after stopAllSync")
    }
}
