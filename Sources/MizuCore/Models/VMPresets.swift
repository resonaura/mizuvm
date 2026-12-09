import Foundation

public struct VMPreset: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let osFamily: VMOSFamily
    public let defaultDiskGB: Int
    public let makeConfig: @Sendable (_ name: String, _ diskPath: String, _ isoPath: String?) -> VMConfig

    public static let all: [VMPreset] = [
        VMPreset(
            id: "vista-aero",
            title: "Windows Vista (Aero + DirectX 9)",
            subtitle: "Patched QEMU VMVGA 3D + DXVK + MoltenVK Metal GPU",
            osFamily: .windowsVista,
            defaultDiskGB: 24,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Aero Glass + DirectX 9.0c via VMVGA 3D -> DXVK -> MoltenVK (Metal)",
                    osFamily: .windowsVista,
                    backend: .aero3d,
                    architecture: .x86_64,
                    machine: .pc,
                    cpuModel: "Skylake-Client",
                    cpuCores: 3,
                    forceMulticore: true,
                    useHypervisor: false,
                    memoryMB: 2048,
                    jitCacheMB: 512,
                    display: .vmvga,
                    vramMB: 256,
                    vgpuGeneration: 9,
                    dynamicResolution: true,
                    diskPath: diskPath,
                    diskBus: .ide,
                    cdromISOPath: isoPath,
                    audio: .usbAudio,
                    network: .e1000,
                    usbTablet: true,
                    clipboardSharing: true,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win7-aero",
            title: "Windows 7 (Aero + DirectX 9)",
            subtitle: "Patched QEMU VMVGA 3D + DXVK + MoltenVK Metal GPU",
            osFamily: .windows7,
            defaultDiskGB: 32,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Windows 7 Aero Glass + DirectX 9.0c via Metal GPU",
                    osFamily: .windows7,
                    backend: .aero3d,
                    architecture: .x86_64,
                    machine: .pc,
                    cpuModel: "Skylake-Client",
                    cpuCores: 3,
                    forceMulticore: true,
                    useHypervisor: false,
                    memoryMB: 2048,
                    jitCacheMB: 512,
                    display: .vmvga,
                    vramMB: 256,
                    vgpuGeneration: 9,
                    dynamicResolution: true,
                    diskPath: diskPath,
                    diskBus: .ahci,
                    cdromISOPath: isoPath,
                    audio: .intelHDA,
                    network: .e1000,
                    usbTablet: true,
                    clipboardSharing: true,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "winxp",
            title: "Windows XP SP3",
            subtitle: "2-core MTTCG, 1 GB RAM, 256 MB JIT, AC97 + RTL8139",
            osFamily: .windowsXP,
            defaultDiskGB: 12,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Windows XP SP3 tuned for Apple Silicon TCG",
                    osFamily: .windowsXP,
                    backend: .standard,
                    architecture: .x86_64,
                    machine: .pc,
                    cpuModel: "qemu64",
                    cpuCores: 2,
                    forceMulticore: true,
                    useHypervisor: false,
                    memoryMB: 1024,
                    jitCacheMB: 256,
                    display: .stdVGA,
                    vramMB: 64,
                    dynamicResolution: false,
                    diskPath: diskPath,
                    diskBus: .ide,
                    cdromISOPath: isoPath,
                    audio: .ac97,
                    network: .rtl8139,
                    usbTablet: true,
                    clipboardSharing: true,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "winme",
            title: "Windows ME",
            subtitle: "i386 Pentium, 512 MB RAM, VGA (vmdisp9x), SB16 + PCnet",
            osFamily: .windowsME,
            defaultDiskGB: 4,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Windows ME (single-core, 512 MB VCACHE-safe, Bochs VBE for vmdisp9x)",
                    osFamily: .windowsME,
                    backend: .standard,
                    architecture: .i386,
                    machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1,
                    forceMulticore: false,
                    useHypervisor: false,
                    memoryMB: 512,
                    jitCacheMB: 256,
                    display: .stdVGA,
                    vramMB: 32,
                    dynamicResolution: false,
                    diskPath: diskPath,
                    diskBus: .ide,
                    cdromISOPath: isoPath,
                    audio: .sb16,
                    network: .pcnet,
                    usbTablet: false,
                    clipboardSharing: false,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win98",
            title: "Windows 98 SE",
            subtitle: "i386 Pentium, 256 MB RAM, Cirrus / VGA, SB16 + PCnet",
            osFamily: .windows98,
            defaultDiskGB: 2,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Windows 98 SE vintage i586",
                    osFamily: .windows98,
                    backend: .standard,
                    architecture: .i386,
                    machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1,
                    forceMulticore: false,
                    useHypervisor: false,
                    memoryMB: 256,
                    jitCacheMB: 256,
                    display: .cirrus,
                    vramMB: 16,
                    dynamicResolution: false,
                    diskPath: diskPath,
                    diskBus: .ide,
                    cdromISOPath: isoPath,
                    audio: .sb16,
                    network: .pcnet,
                    usbTablet: false,
                    clipboardSharing: false,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "win95",
            title: "Windows 95 RTM (i586)",
            subtitle: "Authentic Intel Pentium, 256 MB RAM, Cirrus 5446, SB16",
            osFamily: .windows95,
            defaultDiskGB: 2,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Stock Windows 95 RTM on Pentium i586 + 256 MB TCG JIT",
                    osFamily: .windows95,
                    backend: .standard,
                    architecture: .i386,
                    machine: .pc,
                    cpuModel: "pentium",
                    cpuCores: 1,
                    forceMulticore: false,
                    useHypervisor: false,
                    memoryMB: 256,
                    jitCacheMB: 256,
                    display: .cirrus,
                    vramMB: 16,
                    dynamicResolution: false,
                    diskPath: diskPath,
                    diskBus: .ide,
                    cdromISOPath: isoPath,
                    audio: .sb16,
                    network: .pcnet,
                    usbTablet: false,
                    clipboardSharing: false,
                    rtcLocalTime: true
                )
            }
        ),
        VMPreset(
            id: "linux-arm64",
            title: "Linux (ARM64 HVF)",
            subtitle: "Native Apple Silicon virtualization (HVF), VirtIO",
            osFamily: .linux,
            defaultDiskGB: 20,
            makeConfig: { name, diskPath, isoPath in
                VMConfig(
                    name: name,
                    notes: "Native ARM64 Linux via Apple Hypervisor.framework",
                    osFamily: .linux,
                    backend: .standard,
                    architecture: .aarch64,
                    machine: .virt,
                    cpuModel: "host",
                    cpuCores: 4,
                    forceMulticore: false,
                    useHypervisor: true,
                    memoryMB: 2048,
                    jitCacheMB: 0,
                    display: .virtioVGA,
                    vramMB: 128,
                    dynamicResolution: false,
                    diskPath: diskPath,
                    diskBus: .virtio,
                    cdromISOPath: isoPath,
                    audio: .intelHDA,
                    network: .virtioNet,
                    usbTablet: true,
                    clipboardSharing: false,
                    rtcLocalTime: false
                )
            }
        ),
    ]
}
