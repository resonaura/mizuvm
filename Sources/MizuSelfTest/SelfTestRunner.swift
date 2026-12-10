import CoreGraphics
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
            ("QemuArgBuilder Win95 i386 + Aero 3D Metal", testWin95Args),
            ("QemuArgBuilder XP MTTCG + Extra Disk", testXpExtraDriveArgs),
            ("QemuArgBuilder Vista Aero 3D VMVGA + DXVK", testVistaAeroArgs),
            ("QemuArgBuilder All Windows 3.11 to 11 + ARM64 HVF/UEFI", testFullWindowsPresetMatrix),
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
            ("ScreenshotCodec Blank Filter + Atomic PNG Encode", testScreenshotCodec),
            ("DriverGuide Windows 95 Graphics Steps", testDriverGuide),
            ("RetinaDisplayMath Pixel Scaling + Native Point Size", testRetinaMath),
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
        try assertTrue(spec.arguments.contains("tcg,thread=single,tb-size=512"), "expected single-thread 512MB JIT")
        try assertTrue(spec.arguments.contains("cirrus-vga"), "expected cirrus-vga")
        try assertTrue(spec.arguments.contains("file=/tmp/win95.qcow2,format=qcow2,if=ide,index=0,cache=writeback,aio=threads"), "expected writeback AIO")
        try assertTrue(spec.arguments.contains("sb16,audiodev=snd0"), "expected sb16")
        try assertTrue(
            spec.arguments.contains("coreaudio,id=snd0,in.voices=0,out.buffer-length=46440,out.buffer-count=8,timer-period=5000"),
            "expected Bluetooth/TCG-tuned CoreAudio audiodev"
        )
        try assertTrue(spec.arguments.contains("if=none,id=cd0,media=cdrom,readonly=on,aio=threads,file=/tmp/drv.iso"), "expected CD ISO")

        // Verify Win95 Hardware 3D (Aero Metal VMVGA + vmdisp9x) mode
        let fm = FileManager.default
        let fakeRoot = "/tmp/mizuvm-fake-aero-w95-\(UUID().uuidString)"
        try fm.createDirectory(atPath: "\(fakeRoot)/runtime/bin", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: "\(fakeRoot)/runtime/lib", withIntermediateDirectories: true)
        let fakeQemu = "\(fakeRoot)/runtime/bin/qemu-system-x86_64"
        fm.createFile(atPath: fakeQemu, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(atPath: fakeRoot) }

        let aeroW95 = preset.makeConfig(
            name: "Windows 95 3D",
            diskPath: "/tmp/win95.qcow2",
            isoPath: "/tmp/drv.iso",
            architecture: .i386,
            useHypervisor: false,
            useAero3D: true
        )
        let aeroSpec = try QemuArgBuilder().build(
            config: aeroW95,
            qmpSocketPath: "/tmp/test-w95-3d.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )
        try assertEq(aeroSpec.executablePath, fakeQemu)
        try assertTrue(aeroSpec.arguments.contains("vmvga,vgpu=9,debug=off,vgamem_mb=64"), "expected Win95 Aero vmvga 3D")
        try assertTrue(aeroSpec.arguments.contains("pc,vmport=on"), "expected Win95 vmport")
    }

    static func testFullWindowsPresetMatrix() throws {
        let requiredIds = ["win311", "win95", "win98", "winme", "winnt4", "win2000", "winxp", "vista-aero", "win7-aero", "win81", "win10", "win11", "linux"]
        for id in requiredIds {
            try assertTrue(VMPreset.all.contains(where: { $0.id == id }), "missing preset \(id)")
        }
        guard let win11 = VMPreset.all.first(where: { $0.id == "win11" }) else {
            throw AssertionFailure(description: "Missing win11 preset")
        }
        try assertTrue(win11.supportedArchitectures.contains(.aarch64), "Win11 must offer ARM64")
        try assertTrue(win11.supportedArchitectures.contains(.x86_64), "Win11 must offer x86_64")

        let armCfg = win11.makeConfig(
            name: "Windows 11 ARM64",
            diskPath: "/tmp/w11-arm.qcow2",
            isoPath: "/tmp/w11.iso",
            architecture: .aarch64,
            useHypervisor: true,
            useAero3D: false
        )
        try assertTrue(armCfg.useUEFI, "Win11 ARM64 requires UEFI")
        let armSpec = try QemuArgBuilder().build(
            config: armCfg,
            qmpSocketPath: "/tmp/test-w11.sock",
            logsDir: "/tmp/mizu-test-logs/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        try assertTrue(armSpec.arguments.contains("virt,highmem=on"), "expected ARM64 virt highmem")
        try assertTrue(armSpec.arguments.contains("qemu-xhci,id=xhci"), "expected ARM64 xHCI")
        try assertTrue(armSpec.arguments.contains("usb-tablet,bus=xhci.0"), "expected xHCI tablet")
        if VMArchitecture.hostArchitecture == .aarch64 {
            try assertTrue(armSpec.arguments.contains("hvf"), "expected Apple Silicon HVF for ARM64")
        }

        guard let win7 = VMPreset.all.first(where: { $0.id == "win7-aero" }),
              let win95 = VMPreset.all.first(where: { $0.id == "win95" }) else {
            throw AssertionFailure(description: "Missing win7/win95 presets")
        }
        try assertTrue(win7.supportsVirtualization(on: .x86_64), "Intel Mac must offer HVF for Win7")
        try assertTrue(!win7.supportsVirtualization(on: .aarch64), "Apple Silicon emulates x86 Win7")
        try assertTrue(!win95.supportsVirtualization(on: .x86_64), "Win95 stays in TCG to avoid speed bug")

        guard let win311 = VMPreset.all.first(where: { $0.id == "win311" }) else {
            throw AssertionFailure(description: "Missing win311 preset")
        }
        let w311Cfg = win311.makeConfig("Windows 3.11", "/tmp/w311.qcow2", nil)
        try assertEq(w311Cfg.memoryMB, 32)
        try assertEq(w311Cfg.cpuModel, "486")
    }

    static func testXpExtraDriveArgs() throws {
        guard let preset = VMPreset.all.first(where: { $0.id == "winxp" }) else {
            throw AssertionFailure(description: "Missing winxp preset")
        }
        var config = preset.makeConfig(
            name: "Windows XP",
            diskPath: "/tmp/xp.qcow2",
            isoPath: nil,
            architecture: .x86_64,
            useHypervisor: false,
            useAero3D: false
        )
        config.extraDrives = [VMExtraDrive(path: "/tmp/data.qcow2", bus: .ide, readOnly: false)]
        let spec = try QemuArgBuilder().build(
            config: config,
            qmpSocketPath: "/tmp/test-xp.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        try assertTrue(spec.arguments.contains("tcg,thread=multi,tb-size=512"), "expected MTTCG")
        try assertTrue(spec.arguments.contains("file=/tmp/xp.qcow2,format=qcow2,if=ide,index=0,cache=writeback,aio=threads"), "expected primary IDE writeback")
        try assertTrue(spec.arguments.contains("file=/tmp/data.qcow2,format=qcow2,if=ide,index=1,cache=writeback,aio=threads"), "expected extra IDE writeback")
        try assertTrue(spec.arguments.contains("usb-ehci,id=ehci"), "expected USB 2.0 EHCI for WinXP")
        try assertTrue(spec.arguments.contains("usb-tablet,bus=ehci.0"), "expected tablet on EHCI bus")
        try assertTrue(spec.arguments.contains("base=localtime,clock=host,driftfix=slew"), "expected driftfix RTC")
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
        let config = preset.makeConfig(
            name: "Vista Aero",
            diskPath: "/tmp/vista.qcow2",
            isoPath: "/tmp/guest-tools.iso",
            architecture: .x86_64,
            useHypervisor: false,
            useAero3D: true
        )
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
        try assertTrue(spec.arguments.contains("usb-audio,bus=usb-bus.0,audiodev=snd0,multi=off"), "expected UHCI usb-audio for Vista")
        try assertTrue(spec.arguments.contains("-usb"), "expected UHCI bus for Vista usb-audio")
        try assertEq(spec.environment["VMVGA_LIBDIR"], libDir)
        try assertEq(spec.environment["SDL_RENDER_DRIVER"], "opengl")
        try assertEq(spec.environment["DXVK_MVK_COMPLETION_FENCE"], "1")

        // Q35 already embeds ICH9 AHCI on ide.0..ide.5; verify no redundant ahci0 controller is created
        var q35Config = config
        q35Config.machine = .q35
        let q35Spec = try QemuArgBuilder().build(
            config: q35Config,
            qmpSocketPath: "/tmp/test-q35.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )
        try assertTrue(!q35Spec.arguments.contains("ahci,id=ahci0"), "Q35 must reuse built-in AHCI instead of adding ahci0")
        try assertTrue(q35Spec.arguments.contains("ide-hd,drive=hd0,bus=ide.0,bootindex=0"), "expected Q35 ide.0 boot disk")
        try assertTrue(q35Spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ide.1"), "expected Q35 ide.1 CD-ROM")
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
        guard let vistaPreset = VMPreset.all.first(where: { $0.id == "vista-aero" }) else {
            throw AssertionFailure(description: "Missing vista-aero preset")
        }
        let vm = vistaPreset.makeConfig(
            name: "Roundtrip Vista",
            diskPath: "/tmp/disk.qcow2",
            isoPath: "/tmp/tools.iso",
            architecture: .x86_64,
            useHypervisor: false,
            useAero3D: true
        )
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

    static func testScreenshotCodec() throws {
        func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8) throws -> CGImage {
            var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
            }
            guard let provider = CGDataProvider(data: Data(bytes) as CFData),
                  let img = CGImage(
                    width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
                  ) else {
                throw AssertionFailure(description: "Failed constructing test CGImage")
            }
            return img
        }
        try assertTrue(ScreenshotCodec.isMostlyBlank(try solid(0, 0, 0)), "black frame should be blank")
        let teal = try solid(0, 128, 128)
        try assertTrue(!ScreenshotCodec.isMostlyBlank(teal), "Win95 teal desktop must not be blank")
        let path = "/tmp/mizuvm-self-shot-\(getpid()).png"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try ScreenshotCodec.savePNG(teal, to: path)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        try assertEq(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    static func testDriverGuide() throws {
        guard let win95 = VMPreset.all.first(where: { $0.id == "win95" }) else {
            throw AssertionFailure(description: "Missing win95 preset")
        }
        var cfg95 = win95.makeConfig("Windows 95", "/tmp/w95.qcow2", nil)
        cfg95.display = .vmvga
        try assertTrue(!cfg95.osFamily.supportsACPI, "Win95 lacks ACPI")
        try assertTrue(VMOSFamily.windowsXP.supportsACPI, "WinXP supports ACPI")
        let guide = DriverGuide.make(for: cfg95)
        try assertTrue(guide != nil, "expected DriverGuide for Win95")
        try assertTrue(guide?.steps.contains { $0.cdPath == "D:\\01-Graphics-3D-Win95" } == true, "expected graphics driver CD folder")
        try assertTrue(guide?.steps.contains { $0.detail.contains("vmdisp9x.inf") } == true, "expected vmdisp9x.inf guidance")

        guard let linux = VMPreset.all.first(where: { $0.id == "linux" }) else {
            throw AssertionFailure(description: "Missing linux preset")
        }
        try assertTrue(DriverGuide.make(for: linux.makeConfig("Linux", "/tmp/l.qcow2", nil)) == nil, "Linux should not need driver guide")
    }

    static func testRetinaMath() throws {
        let hi = RetinaDisplayMath.scaledGuestSize(canvasWidth: 1024, canvasHeight: 768, retinaMode: true, backingScale: 2.0)
        try assertEq(hi.width, 2048)
        try assertEq(hi.height, 1536)

        let std = RetinaDisplayMath.scaledGuestSize(canvasWidth: 1024, canvasHeight: 768, retinaMode: false, backingScale: 2.0)
        try assertEq(std.width, 1024)
        try assertEq(std.height, 768)

        let ptsHi = RetinaDisplayMath.nativePointSize(guestWidth: 2048, guestHeight: 1536, retinaMode: true, backingScale: 2.0)
        try assertEq(Int(ptsHi.width), 1024)
        try assertEq(Int(ptsHi.height), 768)

        let ptsStd = RetinaDisplayMath.nativePointSize(guestWidth: 1024, guestHeight: 768, retinaMode: false, backingScale: 2.0)
        try assertEq(Int(ptsStd.width), 1024)
        try assertEq(Int(ptsStd.height), 768)

        let visible = CGRect(x: 0, y: 60, width: 1512, height: 882)
        let original = CGRect(x: 200, y: 180, width: 800, height: 652)
        let filled = RetinaDisplayMath.heightFillWindowFrame(
            currentFrame: original,
            visibleFrame: visible,
            chromeSize: CGSize(width: 0, height: 52),
            guestSize: CGSize(width: 1024, height: 768),
            lockAspectRatio: true,
            stretchFill: false
        )
        try assertEq(Int(filled.height), 882)
        try assertEq(Int(filled.minY), 60)
        try assertEq(Int(filled.width), 1107)

        let restored = RetinaDisplayMath.restoredWindowFrame(
            savedFrame: original,
            visibleFrame: visible,
            chromeSize: CGSize(width: 0, height: 52),
            guestSize: CGSize(width: 1024, height: 768),
            lockAspectRatio: true,
            stretchFill: false,
            savedAspect: 1024.0 / 768.0
        )
        try assertEq(restored, original)
    }
}
