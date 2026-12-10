import Foundation

public struct VMPreset: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let osFamily: VMOSFamily
    public let defaultDiskGB: Int
    public let supportedArchitectures: [VMArchitecture]
    public let supportsAero3D: Bool
    private let builder: @Sendable (
        _ name: String,
        _ diskPath: String,
        _ isoPath: String?,
        _ arch: VMArchitecture,
        _ useHypervisor: Bool,
        _ useAero3D: Bool
    ) -> VMConfig

    public var defaultArchitecture: VMArchitecture {
        if let native = supportedArchitectures.first(where: { $0.canVirtualizeOnCurrentHost }) {
            return native
        }
        return supportedArchitectures.first ?? .x86_64
    }

    /// Win3.11 / Win95 / Win98 / WinME crash with protection errors on >2 GHz CPUs under HVF,
    /// so they stay in tuned TCG emulation while NT4/2000/XP/Vista/7/8/10/11 and Linux use HVF
    /// whenever the host Mac CPU architecture matches.
    public func supportsVirtualization(on host: VMArchitecture = .hostArchitecture) -> Bool {
        guard !osFamily.isWin9xOrDOS else { return false }
        return supportedArchitectures.contains { arch in
            switch host {
            case .aarch64: return arch == .aarch64
            case .x86_64, .i386: return arch == .x86_64 || arch == .i386
            }
        }
    }

    /// Standard 3-argument helper preserving compatibility with tests and quick creation.
    public func makeConfig(_ name: String, _ diskPath: String, _ isoPath: String?) -> VMConfig {
        let arch = supportedArchitectures.first ?? .x86_64
        let preferNativeHvf: Bool = {
            guard arch.canVirtualizeOnCurrentHost else { return false }
            if VMArchitecture.hostArchitecture == .x86_64 {
                return !osFamily.isWin9xOrDOS
            }
            return osFamily == .linux || osFamily == .windows10 || osFamily == .windows11
        }()
        let defaultAero = (id == "vista-aero" || id == "win7-aero") && !preferNativeHvf
        return builder(name, diskPath, isoPath, arch, preferNativeHvf, defaultAero && arch != .aarch64)
    }

    /// Full UTM-style builder allowing explicit architecture (`ARM64` / `x86_64` / `i386`),
    /// execution mode (`Virtualize HVF` vs `Emulate TCG`), and 3D GPU backend selection.
    public func makeConfig(
        name: String,
        diskPath: String,
        isoPath: String?,
        architecture: VMArchitecture,
        useHypervisor: Bool,
        useAero3D: Bool
    ) -> VMConfig {
        let validArch = supportedArchitectures.contains(architecture) ? architecture : defaultArchitecture
        let validHvf = useHypervisor && validArch.canVirtualizeOnCurrentHost && !osFamily.isWin9xOrDOS
        let validAero = useAero3D && supportsAero3D && validArch != .aarch64 && !validHvf
        return builder(name, diskPath, isoPath, validArch, validHvf, validAero)
    }

    private static func tunedCores(hvf: Bool, maxTcgCores: Int = 3) -> Int {
        let host = max(1, RuntimeLocator.hostCoreCount())
        if hvf {
            return min(4, max(2, host / 2))
        }
        return min(maxTcgCores, max(1, host - 1))
    }

    // MARK: - Complete Windows 3.11 → Windows 11 + Linux Preset Catalog

    public static let all: [VMPreset] = [
        VMPreset(
            id: "win11",
            title: "Windows 11",
            subtitle: "ARM64 on Apple Silicon (native) or x64 on Intel Macs, Aero 3D Metal",
            osFamily: .windows11,
            defaultDiskGB: 64,
            supportedArchitectures: [.aarch64, .x86_64],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                if arch == .aarch64 {
                    return VMConfig(
                        name: name, osFamily: .windows11, backend: .standard,
                        architecture: .aarch64, machine: .virt, cpuModel: hvf ? "host" : "max",
                        cpuCores: tunedCores(hvf: hvf, maxTcgCores: 4), forceMulticore: !hvf,
                        useHypervisor: hvf, useUEFI: true,
                        memoryMB: 4096, jitCacheMB: hvf ? 0 : 1024,
                        display: .ramfb, vramMB: 256, dynamicResolution: false,
                        diskPath: disk, diskBus: .virtio, cdromISOPath: iso,
                        audio: .intelHDA, network: .virtioNet, usbTablet: true,
                        clipboardSharing: true, rtcLocalTime: true
                    )
                }
                return VMConfig(
                    name: name, osFamily: .windows11, backend: aero ? .aero3d : .standard,
                    architecture: .x86_64, machine: aero ? .pc : .q35,
                    cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: true,
                    memoryMB: 4096, jitCacheMB: hvf ? 0 : 1024,
                    display: aero ? .vmvga : .stdVGA, vramMB: 256, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ahci, cdromISOPath: iso,
                    audio: .intelHDA, network: .e1000, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win10",
            title: "Windows 10",
            subtitle: "ARM64 on Apple Silicon (native) or x64 on Intel Macs, Aero 3D Metal",
            osFamily: .windows10,
            defaultDiskGB: 48,
            supportedArchitectures: [.aarch64, .x86_64],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                if arch == .aarch64 {
                    return VMConfig(
                        name: name, osFamily: .windows10, backend: .standard,
                        architecture: .aarch64, machine: .virt, cpuModel: hvf ? "host" : "max",
                        cpuCores: tunedCores(hvf: hvf, maxTcgCores: 4), forceMulticore: !hvf,
                        useHypervisor: hvf, useUEFI: true,
                        memoryMB: 4096, jitCacheMB: hvf ? 0 : 1024,
                        display: .ramfb, vramMB: 256, dynamicResolution: false,
                        diskPath: disk, diskBus: .virtio, cdromISOPath: iso,
                        audio: .intelHDA, network: .virtioNet, usbTablet: true,
                        clipboardSharing: true, rtcLocalTime: true
                    )
                }
                return VMConfig(
                    name: name, osFamily: .windows10, backend: aero ? .aero3d : .standard,
                    architecture: .x86_64, machine: aero ? .pc : .q35,
                    cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: true,
                    memoryMB: 4096, jitCacheMB: hvf ? 0 : 1024,
                    display: aero ? .vmvga : .stdVGA, vramMB: 256, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ahci, cdromISOPath: iso,
                    audio: .intelHDA, network: .e1000, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win81",
            title: "Windows 8 / 8.1",
            subtitle: "64-bit or 32-bit, Aero 3D Metal, AHCI, Intel HD Audio + Intel e1000",
            osFamily: .windows8,
            defaultDiskGB: 32,
            supportedArchitectures: [.x86_64, .i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windows8, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: false,
                    memoryMB: 2048, jitCacheMB: hvf ? 0 : 1024,
                    display: aero ? .vmvga : .stdVGA, vramMB: 256, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ahci, cdromISOPath: iso,
                    audio: .intelHDA, network: .e1000, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win7-aero",
            title: "Windows 7",
            subtitle: "Aero Glass + DirectX 9 on Metal, AHCI, Intel HD Audio + Intel e1000",
            osFamily: .windows7,
            defaultDiskGB: 32,
            supportedArchitectures: [.x86_64, .i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windows7, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: false,
                    memoryMB: 2048, jitCacheMB: hvf ? 0 : 1024,
                    display: aero ? .vmvga : .stdVGA, vramMB: 256, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ahci, cdromISOPath: iso,
                    audio: .intelHDA, network: .e1000, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "vista-aero",
            title: "Windows Vista",
            subtitle: "Aero Glass + DirectX 9 on Metal, AHCI, USB Audio + Intel e1000",
            osFamily: .windowsVista,
            defaultDiskGB: 24,
            supportedArchitectures: [.x86_64, .i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windowsVista, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: false,
                    memoryMB: 2048, jitCacheMB: hvf ? 0 : 1024,
                    display: aero ? .vmvga : .stdVGA, vramMB: 256, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ahci, cdromISOPath: iso,
                    audio: .usbAudio, network: .e1000, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "winxp",
            title: "Windows XP SP3",
            subtitle: "SVGA 3D on Metal, 2-core MTTCG, AC97 + Realtek RTL8139",
            osFamily: .windowsXP,
            defaultDiskGB: 12,
            supportedArchitectures: [.x86_64, .i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windowsXP, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "qemu64",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 2), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: false,
                    memoryMB: 1024, jitCacheMB: hvf ? 0 : 512,
                    display: aero ? .vmvga : .stdVGA, vramMB: 128, vgpuGeneration: 9,
                    dynamicResolution: aero,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .ac97, network: .rtl8139, usbTablet: true,
                    clipboardSharing: true, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win2000",
            title: "Windows 2000 SP4",
            subtitle: "SVGA 3D on Metal, Pentium III, 512 MB RAM, AC97 + Realtek RTL8139",
            osFamily: .windows2000,
            defaultDiskGB: 8,
            supportedArchitectures: [.i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windows2000, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "pentium3",
                    cpuCores: 1, forceMulticore: false, useHypervisor: hvf, useUEFI: false,
                    memoryMB: 512, jitCacheMB: hvf ? 0 : 512,
                    display: aero ? .vmvga : .vmwareSVGA, vramMB: 64, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .ac97, network: .rtl8139, usbTablet: true,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "winnt4",
            title: "Windows NT 4.0",
            subtitle: "Pentium II, 256 MB RAM, Standard VGA, Sound Blaster 16 + AMD PCnet",
            osFamily: .windowsNT4,
            defaultDiskGB: 4,
            supportedArchitectures: [.i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, hvf, aero in
                VMConfig(
                    name: name, osFamily: .windowsNT4, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: hvf ? "host" : "pentium2",
                    cpuCores: 1, forceMulticore: false, useHypervisor: hvf, useUEFI: false,
                    memoryMB: 256, jitCacheMB: hvf ? 0 : 256,
                    display: aero ? .vmvga : .stdVGA, vramMB: 32, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .sb16, network: .pcnet, usbTablet: false,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "winme",
            title: "Windows ME",
            subtitle: "SVGA 3D on Metal (DirectX 9), 512 MB RAM, AC97 + Realtek RTL8139",
            osFamily: .windowsME,
            defaultDiskGB: 4,
            supportedArchitectures: [.i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, _, aero in
                VMConfig(
                    name: name, osFamily: .windowsME, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1, forceMulticore: false, useHypervisor: false, useUEFI: false,
                    memoryMB: 512, jitCacheMB: 512,
                    display: aero ? .vmvga : .stdVGA, vramMB: 64, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .ac97, network: .rtl8139, usbTablet: false,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win98",
            title: "Windows 98 SE",
            subtitle: "SVGA 3D on Metal (DirectX 9), 256 MB RAM, AC97 + Realtek RTL8139",
            osFamily: .windows98,
            defaultDiskGB: 2,
            supportedArchitectures: [.i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, _, aero in
                VMConfig(
                    name: name, osFamily: .windows98, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1, forceMulticore: false, useHypervisor: false, useUEFI: false,
                    memoryMB: 256, jitCacheMB: 512,
                    display: aero ? .vmvga : .cirrus, vramMB: 64, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .ac97, network: .rtl8139, usbTablet: false,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win95",
            title: "Windows 95 (RTM / OSR2)",
            subtitle: "SVGA 3D on Metal (DirectX 8), Pentium, Sound Blaster 16 + AMD PCnet",
            osFamily: .windows95,
            defaultDiskGB: 2,
            supportedArchitectures: [.i386],
            supportsAero3D: true,
            builder: { name, disk, iso, arch, _, aero in
                VMConfig(
                    name: name, osFamily: .windows95, backend: aero ? .aero3d : .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1, forceMulticore: false, useHypervisor: false, useUEFI: false,
                    memoryMB: 256, jitCacheMB: 512,
                    display: aero ? .vmvga : .cirrus, vramMB: 64, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .sb16, network: .pcnet, usbTablet: false,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win311",
            title: "Windows 3.11 (for Workgroups)",
            subtitle: "Classic 486 / Pentium, 32 MB RAM, Cirrus VGA, Sound Blaster 16 + AMD PCnet",
            osFamily: .windows311,
            defaultDiskGB: 1,
            supportedArchitectures: [.i386],
            supportsAero3D: false,
            builder: { name, disk, iso, arch, _, _ in
                VMConfig(
                    name: name, osFamily: .windows311, backend: .standard,
                    architecture: arch, machine: .pc,
                    cpuModel: "486",
                    cpuCores: 1, forceMulticore: false, useHypervisor: false, useUEFI: false,
                    memoryMB: 32, jitCacheMB: 256,
                    display: .cirrus, vramMB: 16, vgpuGeneration: 9,
                    dynamicResolution: false,
                    diskPath: disk, diskBus: .ide, cdromISOPath: iso,
                    audio: .sb16, network: .pcnet, usbTablet: false,
                    clipboardSharing: false, rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "linux",
            title: "Linux",
            subtitle: "ARM64 on Apple Silicon (native) or x64 on Intel Macs, VirtIO",
            osFamily: .linux,
            defaultDiskGB: 20,
            supportedArchitectures: [.aarch64, .x86_64],
            supportsAero3D: false,
            builder: { name, disk, iso, arch, hvf, _ in
                if arch == .aarch64 {
                    return VMConfig(
                        name: name, osFamily: .linux, backend: .standard,
                        architecture: .aarch64, machine: .virt, cpuModel: hvf ? "host" : "max",
                        cpuCores: tunedCores(hvf: hvf, maxTcgCores: 4), forceMulticore: !hvf,
                        useHypervisor: hvf, useUEFI: true,
                        memoryMB: 2048, jitCacheMB: hvf ? 0 : 512,
                        display: .virtioVGA, vramMB: 128, dynamicResolution: false,
                        diskPath: disk, diskBus: .virtio, cdromISOPath: iso,
                        audio: .intelHDA, network: .virtioNet, usbTablet: true,
                        clipboardSharing: false, rtcLocalTime: false
                    )
                }
                return VMConfig(
                    name: name, osFamily: .linux, backend: .standard,
                    architecture: .x86_64, machine: .q35, cpuModel: hvf ? "host" : "Nehalem",
                    cpuCores: tunedCores(hvf: hvf, maxTcgCores: 3), forceMulticore: !hvf,
                    useHypervisor: hvf, useUEFI: true,
                    memoryMB: 2048, jitCacheMB: hvf ? 0 : 512,
                    display: .virtioVGA, vramMB: 128, dynamicResolution: false,
                    diskPath: disk, diskBus: .virtio, cdromISOPath: iso,
                    audio: .intelHDA, network: .virtioNet, usbTablet: true,
                    clipboardSharing: false, rtcLocalTime: false
                )
            }
        ),
    ]
}
