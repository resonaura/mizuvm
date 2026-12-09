import Foundation

public enum VMArchitecture: String, Codable, CaseIterable, Sendable, Identifiable {
    case x86_64
    case i386
    case aarch64

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .x86_64: return "x86_64 (64-bit / 32-bit PC)"
        case .i386: return "i386 (32-bit Vintage PC)"
        case .aarch64: return "ARM64 (Apple Silicon HVF)"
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
        case .standard: return "Standard QEMU (Cocoa)"
        case .aero3d: return "Aero 3D (VMVGA + DXVK + Metal)"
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
        case .pc: return "pc (i440FX — Win95/98/ME/XP/Aero)"
        case .q35: return "q35 (ICH9 PCIe — Vista/7/10)"
        case .virt: return "virt (ARM64 HVF)"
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

    public var label: String {
        switch self {
        case .vmvga: return "VMware SVGA 3D (Aero + DirectX 9 Metal)"
        case .stdVGA: return "Standard VGA / Bochs VBE (vmdisp9x / XP / Vista)"
        case .cirrus: return "Cirrus CLGD 5446 (Native Win95/98/ME)"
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

    public var label: String {
        switch self {
        case .ide: return "IDE (Max Compatibility)"
        case .ahci: return "AHCI / SATA (Faster Vista/7+)"
        case .virtio: return "VirtIO Block (Fastest with Driver)"
        }
    }
}

public enum VMAudioHardware: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case usbAudio = "usb-audio"
    case intelHDA = "intel-hda"
    case ac97 = "AC97"
    case sb16 = "sb16"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .none: return "Disabled"
        case .usbAudio: return "USB Audio (Recommended for Vista Aero)"
        case .intelHDA: return "Intel HD Audio (Win7+)"
        case .ac97: return "Intel AC97 (WinXP / 98 / ME)"
        case .sb16: return "Sound Blaster 16 (Win95 / 98 / DOS)"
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

    public var label: String {
        switch self {
        case .none: return "Disabled"
        case .e1000: return "Intel PRO/1000 e1000 (Built-in Vista/7)"
        case .rtl8139: return "Realtek RTL8139 (Built-in XP/Vista)"
        case .pcnet: return "AMD PCnet (Built-in Win95/98/ME)"
        case .virtioNet: return "VirtIO Net (Linux / VirtIO Driver)"
        }
    }
}

public enum VMOSFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case windowsVista = "windows-vista"
    case windows7 = "windows-7"
    case windowsXP = "windows-xp"
    case windows2000 = "windows-2000"
    case windowsME = "windows-me"
    case windows98 = "windows-98"
    case windows95 = "windows-95"
    case linux = "linux"
    case other = "other"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .windowsVista: return "Windows Vista"
        case .windows7: return "Windows 7"
        case .windowsXP: return "Windows XP"
        case .windows2000: return "Windows 2000"
        case .windowsME: return "Windows ME"
        case .windows98: return "Windows 98"
        case .windows95: return "Windows 95"
        case .linux: return "Linux"
        case .other: return "Other OS"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .windowsVista, .windows7: return "sparkles.rectangle.stack.fill"
        case .windowsXP, .windows2000: return "desktopcomputer"
        case .windowsME, .windows98, .windows95: return "display"
        case .linux: return "terminal.fill"
        case .other: return "cpu"
        }
    }

    public var defaultIconName: String {
        switch self {
        case .windowsVista, .windows7: return "Windows7"
        case .windowsXP: return "windows-xp"
        case .windows2000: return "windows"
        case .windowsME, .windows98, .windows95: return "windows-9x"
        case .linux: return "linux"
        case .other: return "msdos"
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
    public var memoryMB: Int
    public var jitCacheMB: Int

    public var display: VMDisplayHardware
    public var vramMB: Int
    public var vgpuGeneration: Int
    public var dynamicResolution: Bool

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
        memoryMB: Int = 1024,
        jitCacheMB: Int = 256,
        display: VMDisplayHardware = .stdVGA,
        vramMB: Int = 256,
        vgpuGeneration: Int = 9,
        dynamicResolution: Bool = true,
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
        self.memoryMB = memoryMB
        self.jitCacheMB = jitCacheMB
        self.display = display
        self.vramMB = vramMB
        self.vgpuGeneration = vgpuGeneration
        self.dynamicResolution = dynamicResolution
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

    public static func randomMacAddress() -> String {
        let bytes = (0..<5).map { _ in UInt8.random(in: 0...255) }
        return String(format: "52:%02X:%02X:%02X:%02X:%02X", bytes[0], bytes[1], bytes[2], bytes[3], bytes[4])
    }
}
