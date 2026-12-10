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
            ("QemuArgBuilder Shell Argument Splitting", testShellArgSplitter),
            ("UtmImporter Synthetic Bundle + Suspended Guard", testUtmImport),
            ("VMStore JSON Roundtrip Persistence", testVMStoreRoundtrip),
            ("QmpClient Snapshot Table Parser", testParseSnapshots),
            ("QmpClient Live Unix Socket Handshake + Powerdown", testLiveUnixSocketQmp),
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
}
