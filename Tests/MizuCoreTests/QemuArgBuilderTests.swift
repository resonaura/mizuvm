import Foundation
import XCTest
@testable import MizuCore

final class QemuArgBuilderTests: XCTestCase {
    func testWin95Args() throws {
        let preset = try XCTUnwrap(VMPreset.all.first { $0.id == "win95" })
        let config = preset.makeConfig("Windows 95", "/tmp/win95.qcow2", "/tmp/drv.iso")
        let builder = QemuArgBuilder()
        let spec = try builder.build(
            config: config,
            qmpSocketPath: "/tmp/test-w95.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )

        XCTAssertTrue(spec.executablePath.hasSuffix("qemu-system-i386"))
        XCTAssertTrue(spec.arguments.contains("pentium"))
        XCTAssertTrue(spec.arguments.contains("tcg,thread=single,tb-size=512"))
        XCTAssertTrue(spec.arguments.contains("cirrus-vga"))
        XCTAssertTrue(spec.arguments.contains("file=/tmp/win95.qcow2,format=qcow2,if=ide,index=0,cache=writeback,aio=threads"))
        XCTAssertTrue(spec.arguments.contains("sb16,audiodev=snd0"))
        XCTAssertTrue(spec.arguments.contains("coreaudio,id=snd0,in.voices=0,out.buffer-length=46440,out.buffer-count=8,timer-period=5000"))
        XCTAssertTrue(spec.arguments.contains { $0.contains("pcnet,netdev=net0") })
        XCTAssertTrue(spec.arguments.contains("if=none,id=cd0,media=cdrom,readonly=on,aio=threads,file=/tmp/drv.iso"))
        XCTAssertTrue(spec.arguments.contains("unix:/tmp/test-w95.sock,server=on,wait=off"))
    }

    func testNativeWindowVncArgs() throws {
        let preset = try XCTUnwrap(VMPreset.all.first { $0.id == "win95" })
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
        XCTAssertEqual(spec.vncSocketPath, "/tmp/test-w95.vnc")
        XCTAssertTrue(spec.arguments.contains("none"))
        XCTAssertTrue(spec.arguments.contains("unix:/tmp/test-w95.vnc"))
        XCTAssertFalse(spec.arguments.contains("cocoa"))
    }

    func testXpExtraDriveArgs() throws {
        let preset = try XCTUnwrap(VMPreset.all.first { $0.id == "winxp" })
        var config = preset.makeConfig(
            name: "Windows XP",
            diskPath: "/tmp/xp.qcow2",
            isoPath: nil,
            architecture: .x86_64,
            useHypervisor: false,
            useAero3D: false
        )
        config.extraDrives = [VMExtraDrive(path: "/tmp/data.qcow2", bus: .ide, readOnly: false)]
        let builder = QemuArgBuilder()
        let spec = try builder.build(
            config: config,
            qmpSocketPath: "/tmp/test-xp.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )

        XCTAssertTrue(spec.arguments.contains("tcg,thread=multi,tb-size=512"))
        XCTAssertTrue(spec.arguments.contains("file=/tmp/xp.qcow2,format=qcow2,if=ide,index=0,cache=writeback,aio=threads"))
        XCTAssertTrue(spec.arguments.contains("file=/tmp/data.qcow2,format=qcow2,if=ide,index=1,cache=writeback,aio=threads"))
        XCTAssertTrue(spec.arguments.contains("usb-ehci,id=ehci"))
        XCTAssertTrue(spec.arguments.contains("base=localtime,clock=host,driftfix=slew"))
        XCTAssertTrue(spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ide.1,unit=0"))
        XCTAssertTrue(spec.arguments.contains("qemu-vdagent,id=vdagent,name=vdagent,clipboard=on"))
    }

    func testVistaAeroArgs() throws {
        let fm = FileManager.default
        let fakeRoot = "/tmp/mizuvm-fake-aero-\(UUID().uuidString)"
        let binDir = "\(fakeRoot)/runtime/bin"
        let libDir = "\(fakeRoot)/runtime/lib"
        try fm.createDirectory(atPath: binDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: libDir, withIntermediateDirectories: true)
        let fakeQemu = "\(binDir)/qemu-system-x86_64"
        fm.createFile(atPath: fakeQemu, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(atPath: fakeRoot) }

        let preset = try XCTUnwrap(VMPreset.all.first { $0.id == "vista-aero" })
        let config = preset.makeConfig(
            name: "Vista Aero",
            diskPath: "/tmp/vista.qcow2",
            isoPath: "/tmp/guest-tools.iso",
            architecture: .x86_64,
            useHypervisor: false,
            useAero3D: true
        )
        let builder = QemuArgBuilder()
        let spec = try builder.build(
            config: config,
            qmpSocketPath: "/tmp/test-vista.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )

        XCTAssertEqual(spec.executablePath, fakeQemu)
        XCTAssertTrue(spec.arguments.contains("pc,vmport=on,hpet=on"))
        XCTAssertTrue(spec.arguments.contains("sdl,window-close=off"))
        XCTAssertTrue(spec.arguments.contains("vmvga,vgpu=9,debug=off,vgamem_mb=256"))
        XCTAssertTrue(spec.arguments.contains("ahci,id=ahci0"))
        XCTAssertTrue(spec.arguments.contains("ide-hd,drive=hd0,bus=ahci0.0,bootindex=0"))
        XCTAssertTrue(spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ahci0.1"))
        XCTAssertTrue(spec.arguments.contains("type=1,manufacturer=VMware,product=VMware Virtual Platform"))
        XCTAssertTrue(spec.arguments.contains("usb-audio,bus=usb-bus.0,audiodev=snd0,multi=off"))
        XCTAssertTrue(spec.arguments.contains("-usb"))
        XCTAssertEqual(spec.environment["VMVGA_LIBDIR"], libDir)
        XCTAssertEqual(spec.environment["SDL_RENDER_DRIVER"], "opengl")
        XCTAssertEqual(spec.environment["DXVK_MVK_COMPLETION_FENCE"], "1")
        XCTAssertEqual(spec.environment["VMVGA_ARTIFACT_FULL_REPLAY"], "1")

        var q35Config = config
        q35Config.machine = .q35
        let q35Spec = try builder.build(
            config: q35Config,
            qmpSocketPath: "/tmp/test-q35.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )
        XCTAssertFalse(q35Spec.arguments.contains("ahci,id=ahci0"))
        XCTAssertTrue(q35Spec.arguments.contains("ide-hd,drive=hd0,bus=ide.0,bootindex=0"))
        XCTAssertTrue(q35Spec.arguments.contains("ide-cd,drive=cd0,id=cdrom,bus=ide.1"))
    }

    func testShellArgSplitter() {
        let parts = QemuArgBuilder.splitShellArgs(#"-snapshot -smbios "type=1,product=Test PC" -name 'My VM'"#)
        XCTAssertEqual(parts, ["-snapshot", "-smbios", "type=1,product=Test PC", "-name", "My VM"])
    }

    func testFullWindowsPresetMatrixAndWin95Aero() throws {
        let requiredIds = ["win311", "win95", "win98", "winme", "winnt4", "win2000", "winxp", "vista-aero", "win7-aero", "win81", "win10", "win11", "linux"]
        for id in requiredIds {
            XCTAssertTrue(VMPreset.all.contains { $0.id == id }, "Missing preset \(id)")
        }

        let win11 = try XCTUnwrap(VMPreset.all.first { $0.id == "win11" })
        XCTAssertEqual(win11.supportedArchitectures, [.aarch64, .x86_64])

        let armCfg = win11.makeConfig(
            name: "Win11 ARM64",
            diskPath: "/tmp/w11.qcow2",
            isoPath: nil,
            architecture: .aarch64,
            useHypervisor: true,
            useAero3D: false
        )
        XCTAssertTrue(armCfg.useUEFI)
        let armSpec = try QemuArgBuilder().build(
            config: armCfg,
            qmpSocketPath: "/tmp/test-w11.sock",
            logsDir: "/tmp/mizu-xc-logs/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false
        )
        XCTAssertTrue(armSpec.arguments.contains("virt,highmem=on"))
        XCTAssertTrue(armSpec.arguments.contains("qemu-xhci,id=xhci"))
        XCTAssertTrue(armSpec.arguments.contains("usb-tablet,bus=xhci.0"))
        if VMArchitecture.hostArchitecture == .aarch64 {
            XCTAssertTrue(armSpec.arguments.contains("hvf"))
        }

        let fm = FileManager.default
        let fakeRoot = "/tmp/mizuvm-fake-aero-w95-xc-\(UUID().uuidString)"
        try fm.createDirectory(atPath: "\(fakeRoot)/runtime/bin", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: "\(fakeRoot)/runtime/lib", withIntermediateDirectories: true)
        let fakeQemu = "\(fakeRoot)/runtime/bin/qemu-system-x86_64"
        fm.createFile(atPath: fakeQemu, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(atPath: fakeRoot) }

        let win95 = try XCTUnwrap(VMPreset.all.first { $0.id == "win95" })
        let aeroW95 = win95.makeConfig(
            name: "Windows 95 3D",
            diskPath: "/tmp/win95.qcow2",
            isoPath: "/tmp/drv.iso",
            architecture: .i386,
            useHypervisor: false,
            useAero3D: true
        )
        let aeroSpec = try QemuArgBuilder().build(
            config: aeroW95,
            qmpSocketPath: "/tmp/test-w95-aero.sock",
            logsDir: "/tmp/logs",
            pipelineCacheDir: "/tmp/cache",
            verifyDiskExists: false,
            customAeroRoot: fakeRoot
        )
        XCTAssertEqual(aeroSpec.executablePath, fakeQemu)
        XCTAssertTrue(aeroSpec.arguments.contains("vmvga,vgpu=9,debug=off,vgamem_mb=64"))
        XCTAssertTrue(aeroSpec.arguments.contains("pc,vmport=on"))
    }
}
