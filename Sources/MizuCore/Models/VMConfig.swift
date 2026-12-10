import Foundation

public enum VMArchitecture: String, Codable, CaseIterable, Sendable, Identifiable {
    case x86_64
    case i386
    case aarch64

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .x86_64: return "x64 (64-bit PC)"
        case .i386: return "x86 (32-bit PC)"
        case .aarch64: return "ARM64 (Apple Silicon)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .x86_64: return "x64 (64-bit)"
        case .i386: return "x86 (32-bit)"
        case .aarch64: return "ARM64"
        }
    }

    /// Compact human-readable name for badges and subtitles (never the raw QEMU identifier).
    public var displayName: String {
        switch self {
        case .x86_64: return "x64"
        case .i386: return "x86"
        case .aarch64: return "ARM64"
        }
    }

    public static var hostArchitecture: VMArchitecture {
        #if arch(arm64)
        return .aarch64
        #else
        return .x86_64
        #endif
    }

    /// True when this guest architecture can run at near-native speed via Apple Hypervisor (HVF)
    /// on the current Mac (`aarch64` on Apple Silicon; `x86_64` / `i386` on Intel Macs).
    public var canVirtualizeOnCurrentHost: Bool {
        switch Self.hostArchitecture {
        case .aarch64:
            return self == .aarch64
        case .x86_64, .i386:
            return self == .x86_64 || self == .i386
        }
    }

    public var qemuBinaryName: String {
        "qemu-system-\(rawValue)"
    }
}

public enum VMBackend: String, Codable, CaseIterable, Sendable, Identifiable {
    case standard
    case aero3d

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: return "Standard QEMU"
        case .aero3d: return "Aero 3D (VMVGA + DXVK + Metal)"
        }
    }
}

public enum VMDisplayMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case nativeWindow = "native"
    case externalWindow = "external"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .nativeWindow: return "MizuVM Native Window"
        case .externalWindow: return "External QEMU Window (SDL / Cocoa)"
        }
    }
}

public enum VMMachine: String, Codable, CaseIterable, Sendable, Identifiable {
    case pc
    case q35
    case virt

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pc: return "PC i440FX (Windows 95 – XP)"
        case .q35: return "Q35 ICH9 PCIe (Vista and later)"
        case .virt: return "ARM Virtual Machine"
        }
    }
}

public enum VMDisplayHardware: String, Codable, CaseIterable, Sendable, Identifiable {
    case vmvga = "vmvga"
    case stdVGA = "VGA"
    case cirrus = "cirrus-vga"
    case vmwareSVGA = "vmware-svga"
    case virtioVGA = "virtio-vga"
    case ramfb = "ramfb"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .vmvga: return "VMware SVGA 3D"
        case .stdVGA: return "Standard VGA"
        case .cirrus: return "Cirrus VGA"
        case .vmwareSVGA: return "VMware SVGA II"
        case .virtioVGA: return "VirtIO GPU"
        case .ramfb: return "RAM Framebuffer"
        }
    }

    public var label: String {
        switch self {
        case .vmvga: return "VMware SVGA 3D (Aero + DirectX 9 Metal)"
        case .stdVGA: return "Standard VGA / Bochs VBE (XP, Vista)"
        case .cirrus: return "Cirrus CLGD 5446 (Windows 95, 98, ME)"
        case .vmwareSVGA: return "VMware SVGA II (2D)"
        case .virtioVGA: return "VirtIO VGA (Linux / Modern)"
        case .ramfb: return "RAMFB (ARM64)"
        }
    }
}

public enum VMDiskBus: String, Codable, CaseIterable, Sendable, Identifiable {
    case ide
    case ahci
    case virtio

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .ide: return "IDE"
        case .ahci: return "SATA"
        case .virtio: return "VirtIO"
        }
    }

    public var label: String {
        switch self {
        case .ide: return "IDE (Max Compatibility)"
        case .ahci: return "SATA / AHCI (Vista and later)"
        case .virtio: return "VirtIO Block (Fastest with Driver)"
        }
    }
}

public enum VMAudioHardware: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case usbAudio = "usb-audio"
    case intelHDA = "intel-hda"
    case ac97 = "AC97"
    case es1370 = "ES1370"
    case sb16 = "sb16"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .none: return "No Audio"
        case .usbAudio: return "USB Audio"
        case .intelHDA: return "Intel HD Audio"
        case .ac97: return "AC97"
        case .es1370: return "Creative ES1370"
        case .sb16: return "Sound Blaster 16"
        }
    }

    public var label: String {
        switch self {
        case .none: return "Disabled"
        case .usbAudio: return "USB Audio (Recommended for Vista)"
        case .intelHDA: return "Intel HD Audio (Windows 7 and later)"
        case .ac97: return "Intel AC97 (Windows 98, ME, XP)"
        case .es1370: return "Creative AudioPCI ES1370 (Windows 98, ME, XP)"
        case .sb16: return "Sound Blaster 16 (DOS, Windows 95, 98)"
        }
    }
}

public enum VMNetworkHardware: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case e1000
    case rtl8139
    case pcnet
    case virtioNet = "virtio-net-pci"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .none: return "No Network"
        case .e1000: return "Intel e1000"
        case .rtl8139: return "Realtek RTL8139"
        case .pcnet: return "AMD PCnet"
        case .virtioNet: return "VirtIO Net"
        }
    }

    public var label: String {
        switch self {
        case .none: return "Disabled"
        case .e1000: return "Intel PRO/1000 (Vista, 7 built-in)"
        case .rtl8139: return "Realtek RTL8139 (XP, Vista built-in)"
        case .pcnet: return "AMD PCnet (Windows 95, 98, ME built-in)"
        case .virtioNet: return "VirtIO Net (Linux, VirtIO driver)"
        }
    }
}

public enum VMOSFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case windows11 = "windows-11"
    case windows10 = "windows-10"
    case windows8 = "windows-8"
    case windows7 = "windows-7"
    case windowsVista = "windows-vista"
    case windowsXP = "windows-xp"
    case windows2000 = "windows-2000"
    case windowsNT4 = "windows-nt4"
    case windowsME = "windows-me"
    case windows98 = "windows-98"
    case windows95 = "windows-95"
    case windows311 = "windows-311"
    case linux = "linux"
    case other = "other"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .windows11: return "Windows 11"
        case .windows10: return "Windows 10"
        case .windows8: return "Windows 8 / 8.1"
        case .windows7: return "Windows 7"
        case .windowsVista: return "Windows Vista"
        case .windowsXP: return "Windows XP"
        case .windows2000: return "Windows 2000"
        case .windowsNT4: return "Windows NT 4.0"
        case .windowsME: return "Windows ME"
        case .windows98: return "Windows 98"
        case .windows95: return "Windows 95"
        case .windows311: return "Windows 3.11"
        case .linux: return "Linux"
        case .other: return "Other OS"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .windows11, .windows10, .windows8: return "square.grid.2x2.fill"
        case .windowsVista, .windows7: return "sparkles.rectangle.stack.fill"
        case .windowsXP, .windows2000, .windowsNT4: return "desktopcomputer"
        case .windowsME, .windows98, .windows95, .windows311: return "display"
        case .linux: return "terminal.fill"
        case .other: return "cpu"
        }
    }

    public var defaultIconName: String {
        switch self {
        case .windows11: return "windows-11"
        case .windows10, .windows8, .windows2000, .windowsNT4: return "windows"
        case .windowsVista, .windows7: return "Windows7"
        case .windowsXP: return "windows-xp"
        case .windowsME, .windows98, .windows95, .windows311: return "windows-9x"
        case .linux: return "linux"
        case .other: return "msdos"
        }
    }

    public var isWin9xOrDOS: Bool {
        switch self {
        case .windows311, .windows95, .windows98, .windowsME:
            return true
        default:
            return false
        }
    }

    /// True when the guest OS handles QMP `system_powerdown` (ACPI power button SCI).
    /// Windows 95, Windows 3.11, and Windows NT 4.0 lack ACPI, so Stop powers QEMU off directly.
    public var supportsACPI: Bool {
        switch self {
        case .windows311, .windows95, .windowsNT4:
            return false
        default:
            return true
        }
    }
}

public struct VMExtraDrive: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var path: String
    public var bus: VMDiskBus
    public var readOnly: Bool

    public init(id: UUID = UUID(), path: String, bus: VMDiskBus = .ide, readOnly: Bool = false) {
        self.id = id
        self.path = path
        self.bus = bus
        self.readOnly = readOnly
    }
}

public struct VMConfig: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var notes: String
    public var osFamily: VMOSFamily
    public var backend: VMBackend
    public var architecture: VMArchitecture
    public var machine: VMMachine
    public var cpuModel: String
    public var cpuCores: Int
    public var forceMulticore: Bool
    public var useHypervisor: Bool
    public var useUEFI: Bool
    public var memoryMB: Int
    public var jitCacheMB: Int

    public var display: VMDisplayHardware
    public var displayMode: VMDisplayMode
    public var vramMB: Int
    public var vgpuGeneration: Int
    public var dynamicResolution: Bool
    public var retinaMode: Bool

    public var diskPath: String
    public var diskBus: VMDiskBus
    public var cdromISOPath: String?
    public var floppyPath: String?
    public var extraDrives: [VMExtraDrive]
    public var bootFromCD: Bool

    public var audio: VMAudioHardware
    public var network: VMNetworkHardware
    public var macAddress: String
    public var usbTablet: Bool
    public var clipboardSharing: Bool
    public var rtcLocalTime: Bool
    public var extraQemuArgs: String

    public var sourceUtmPath: String?
    public var utmSuspendedWarning: Bool
    public var iconName: String?
    public var screenshotPath: String?
    public var createdAt: Date

    public var effectiveIconName: String {
        if let iconName, !iconName.isEmpty {
            return iconName
        }
        return osFamily.defaultIconName
    }

    public init(
        id: UUID = UUID(),
        name: String,
        notes: String = "",
        osFamily: VMOSFamily,
        backend: VMBackend = .standard,
        architecture: VMArchitecture = .x86_64,
        machine: VMMachine = .pc,
        cpuModel: String = "Skylake-Client",
        cpuCores: Int = 2,
        forceMulticore: Bool = true,
        useHypervisor: Bool = false,
        useUEFI: Bool = false,
        memoryMB: Int = 1024,
        jitCacheMB: Int = 256,
        display: VMDisplayHardware = .stdVGA,
        displayMode: VMDisplayMode = .nativeWindow,
        vramMB: Int = 256,
        vgpuGeneration: Int = 9,
        dynamicResolution: Bool = true,
        retinaMode: Bool = false,
        diskPath: String,
        diskBus: VMDiskBus = .ide,
        cdromISOPath: String? = nil,
        floppyPath: String? = nil,
        extraDrives: [VMExtraDrive] = [],
        bootFromCD: Bool = false,
        audio: VMAudioHardware = .ac97,
        network: VMNetworkHardware = .rtl8139,
        macAddress: String = VMConfig.randomMacAddress(),
        usbTablet: Bool = true,
        clipboardSharing: Bool = false,
        rtcLocalTime: Bool = true,
        extraQemuArgs: String = "",
        sourceUtmPath: String? = nil,
        utmSuspendedWarning: Bool = false,
        iconName: String? = nil,
        screenshotPath: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.notes = notes
        self.osFamily = osFamily
        self.backend = backend
        self.architecture = architecture
        self.machine = machine
        self.cpuModel = cpuModel
        self.cpuCores = cpuCores
        self.forceMulticore = forceMulticore
        self.useHypervisor = useHypervisor
        self.useUEFI = useUEFI
        self.memoryMB = memoryMB
        self.jitCacheMB = jitCacheMB
        self.display = display
        self.displayMode = displayMode
        self.vramMB = vramMB
        self.vgpuGeneration = vgpuGeneration
        self.dynamicResolution = dynamicResolution
        self.retinaMode = retinaMode
        self.diskPath = diskPath
        self.diskBus = diskBus
        self.cdromISOPath = cdromISOPath
        self.floppyPath = floppyPath
        self.extraDrives = extraDrives
        self.bootFromCD = bootFromCD
        self.audio = audio
        self.network = network
        self.macAddress = macAddress
        self.usbTablet = usbTablet
        self.clipboardSharing = clipboardSharing
        self.rtcLocalTime = rtcLocalTime
        self.extraQemuArgs = extraQemuArgs
        self.sourceUtmPath = sourceUtmPath
        self.utmSuspendedWarning = utmSuspendedWarning
        self.iconName = iconName
        self.screenshotPath = screenshotPath
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        osFamily = try c.decodeIfPresent(VMOSFamily.self, forKey: .osFamily) ?? .other
        backend = try c.decodeIfPresent(VMBackend.self, forKey: .backend) ?? .standard
        architecture = try c.decodeIfPresent(VMArchitecture.self, forKey: .architecture) ?? .x86_64
        machine = try c.decodeIfPresent(VMMachine.self, forKey: .machine) ?? .pc
        cpuModel = try c.decodeIfPresent(String.self, forKey: .cpuModel) ?? "qemu64"
        cpuCores = try c.decodeIfPresent(Int.self, forKey: .cpuCores) ?? 1
        forceMulticore = try c.decodeIfPresent(Bool.self, forKey: .forceMulticore) ?? false
        useHypervisor = try c.decodeIfPresent(Bool.self, forKey: .useHypervisor) ?? false
        useUEFI = try c.decodeIfPresent(Bool.self, forKey: .useUEFI) ?? false
        memoryMB = try c.decodeIfPresent(Int.self, forKey: .memoryMB) ?? 512
        jitCacheMB = try c.decodeIfPresent(Int.self, forKey: .jitCacheMB) ?? 256
        display = try c.decodeIfPresent(VMDisplayHardware.self, forKey: .display) ?? .stdVGA
        displayMode = try c.decodeIfPresent(VMDisplayMode.self, forKey: .displayMode) ?? .nativeWindow
        vramMB = try c.decodeIfPresent(Int.self, forKey: .vramMB) ?? 64
        vgpuGeneration = try c.decodeIfPresent(Int.self, forKey: .vgpuGeneration) ?? 9
        dynamicResolution = try c.decodeIfPresent(Bool.self, forKey: .dynamicResolution) ?? false
        retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? false
        diskPath = try c.decode(String.self, forKey: .diskPath)
        diskBus = try c.decodeIfPresent(VMDiskBus.self, forKey: .diskBus) ?? .ide
        cdromISOPath = try c.decodeIfPresent(String.self, forKey: .cdromISOPath)
        floppyPath = try c.decodeIfPresent(String.self, forKey: .floppyPath)
        extraDrives = try c.decodeIfPresent([VMExtraDrive].self, forKey: .extraDrives) ?? []
        bootFromCD = try c.decodeIfPresent(Bool.self, forKey: .bootFromCD) ?? false
        audio = try c.decodeIfPresent(VMAudioHardware.self, forKey: .audio) ?? .none
        network = try c.decodeIfPresent(VMNetworkHardware.self, forKey: .network) ?? .rtl8139
        macAddress = try c.decodeIfPresent(String.self, forKey: .macAddress) ?? VMConfig.randomMacAddress()
        usbTablet = try c.decodeIfPresent(Bool.self, forKey: .usbTablet) ?? true
        clipboardSharing = try c.decodeIfPresent(Bool.self, forKey: .clipboardSharing) ?? false
        rtcLocalTime = try c.decodeIfPresent(Bool.self, forKey: .rtcLocalTime) ?? true
        extraQemuArgs = try c.decodeIfPresent(String.self, forKey: .extraQemuArgs) ?? ""
        sourceUtmPath = try c.decodeIfPresent(String.self, forKey: .sourceUtmPath)
        utmSuspendedWarning = try c.decodeIfPresent(Bool.self, forKey: .utmSuspendedWarning) ?? false
        iconName = try c.decodeIfPresent(String.self, forKey: .iconName)
        screenshotPath = try c.decodeIfPresent(String.self, forKey: .screenshotPath)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public static func randomMacAddress() -> String {
        let bytes = (0..<5).map { _ in UInt8.random(in: 0...255) }
        return String(format: "52:%02X:%02X:%02X:%02X:%02X", bytes[0], bytes[1], bytes[2], bytes[3], bytes[4])
    }
}
