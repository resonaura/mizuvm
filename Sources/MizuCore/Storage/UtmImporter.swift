import Foundation

public enum UtmImportError: Error, LocalizedError {
    case missingConfigPlist(String)
    case invalidPlist(String)
    case primaryDiskNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .missingConfigPlist(let path):
            return "UTM bundle is missing config.plist: \(path)"
        case .invalidPlist(let path):
            return "Could not decode UTM config.plist: \(path)"
        case .primaryDiskNotFound(let path):
            return "No primary disk image found inside UTM bundle: \(path)"
        }
    }
}

public struct UtmImporter: Sendable {
    public init() {}

    public func importBundle(
        at bundlePath: String,
        cloneDisksTo destinationDir: String? = nil
    ) throws -> VMConfig {
        let fm = FileManager.default
        let configPath = "\(bundlePath)/config.plist"
        guard fm.fileExists(atPath: configPath) else {
            throw UtmImportError.missingConfigPlist(configPath)
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: configPath))
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UtmImportError.invalidPlist(configPath)
        }

        let dataDir = "\(bundlePath)/Data"
        let info = root["Information"] as? [String: Any] ?? [:]
        let system = root["System"] as? [String: Any] ?? [:]
        let qemu = root["QEMU"] as? [String: Any] ?? [:]
        let sharing = root["Sharing"] as? [String: Any] ?? [:]
        let displays = root["Display"] as? [[String: Any]] ?? []
        let drives = root["Drive"] as? [[String: Any]] ?? []
        let networks = root["Network"] as? [[String: Any]] ?? []
        let sounds = root["Sound"] as? [[String: Any]] ?? []

        let fallbackName = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
        let name = (info["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let vmName = (name?.isEmpty == false ? name! : fallbackName)

        let archRaw = (system["Architecture"] as? String) ?? "x86_64"
        let arch: VMArchitecture = {
            switch archRaw {
            case "i386": return .i386
            case "aarch64": return .aarch64
            default: return .x86_64
            }
        }()

        let targetRaw = (system["Target"] as? String) ?? "pc"
        let machine: VMMachine = {
            if targetRaw.hasPrefix("q35") || targetRaw.contains("q35") { return .q35 }
            if targetRaw.hasPrefix("virt") { return .virt }
            return .pc
        }()

        let osFamily = Self.inferOSFamily(name: vmName, icon: info["Icon"] as? String, arch: arch)

        let rawCpu = (system["CPU"] as? String) ?? "default"
        let cpuModel: String = {
            if rawCpu == "default" {
                switch arch {
                case .i386: return "pentium"
                case .x86_64: return (osFamily == .windowsVista || osFamily == .windows7) ? "Skylake-Client" : "qemu64"
                case .aarch64: return "host"
                }
            }
            return rawCpu
        }()

        let rawCores = (system["CPUCount"] as? Int) ?? 1
        let cpuCores = max(1, rawCores == 0 ? 1 : rawCores)
        let forceMulticore = (system["ForceMulticore"] as? Bool) ?? (cpuCores > 1)
        let useHypervisor = (qemu["Hypervisor"] as? Bool) ?? (arch == .aarch64)
        let memoryMB = max(64, (system["MemorySize"] as? Int) ?? 512)
        let rawJIT = (system["JITCacheSize"] as? Int) ?? 0
        let jitCacheMB = rawJIT > 0 ? rawJIT : 256

        // Display mapping (Homebrew QEMU has VGA / cirrus-vga / vmware-svga / virtio-vga, not qxl-vga)
        let dispHw = (displays.first?["Hardware"] as? String) ?? "VGA"
        let utmNativeRes = (displays.first?["NativeResolution"] as? Bool) ?? false
        let display: VMDisplayHardware = {
            switch dispHw {
            case "cirrus-vga": return .cirrus
            case "vmware-svga": return .vmwareSVGA
            case "virtio-vga", "virtio-gpu-pci", "virtio-gpu-gl-pci": return .virtioVGA
            case "ramfb": return .ramfb
            default: return .stdVGA
            }
        }()

        // Drives
        var primaryDisk: String?
        var primaryBus: VMDiskBus = .ide
        var cdromISO: String?
        var floppyPath: String?
        var extraDrives: [VMExtraDrive] = []

        for d in drives {
            let imageType = (d["ImageType"] as? String) ?? ""
            let iface = ((d["Interface"] as? String) ?? "IDE").lowercased()
            let readOnly = (d["ReadOnly"] as? Bool) ?? false
            guard let imageName = d["ImageName"] as? String, !imageName.isEmpty else { continue }
            let fullPath = "\(dataDir)/\(imageName)"
            guard fm.fileExists(atPath: fullPath) else { continue }

            if imageType == "CD" {
                if cdromISO == nil { cdromISO = fullPath }
            } else if iface == "floppy" {
                if floppyPath == nil { floppyPath = fullPath }
            } else if imageType == "Disk" {
                let bus: VMDiskBus = iface.contains("virtio") ? .virtio : (iface.contains("sata") || iface.contains("ahci") ? .ahci : .ide)
                if primaryDisk == nil {
                    primaryDisk = fullPath
                    primaryBus = bus
                } else {
                    extraDrives.append(VMExtraDrive(path: fullPath, bus: bus, readOnly: readOnly))
                }
            }
        }

        guard var resolvedDisk = primaryDisk else {
            throw UtmImportError.primaryDiskNotFound(bundlePath)
        }

        // Check UTM snapshots.plist for active suspended state
        let isSuspended = Self.isBundleSuspended(at: bundlePath)

        if let destinationDir, !isSuspended {
            try fm.createDirectory(atPath: destinationDir, withIntermediateDirectories: true)
            let destDisk = "\(destinationDir)/\(Self.slug(vmName)).qcow2"
            if !fm.fileExists(atPath: destDisk) {
                try Self.cloneFileAPFS(from: resolvedDisk, to: destDisk)
            }
            resolvedDisk = destDisk
        }

        // Audio
        let soundHw = (sounds.first?["Hardware"] as? String) ?? ""
        let audio: VMAudioHardware = {
            switch soundHw.lowercased() {
            case "sb16": return .sb16
            case "ac97": return .ac97
            case "intel-hda": return .intelHDA
            case "usb-audio": return .usbAudio
            case "": return .none
            default: return .ac97
            }
        }()

        // Network
        let netHw = (networks.first?["Hardware"] as? String) ?? "rtl8139"
        let network: VMNetworkHardware = {
            switch netHw.lowercased() {
            case "pcnet": return .pcnet
            case "e1000", "e1000e": return .e1000
            case "virtio-net-pci": return .virtioNet
            case "": return .none
            default: return .rtl8139
            }
        }()
        let mac = (networks.first?["MacAddress"] as? String) ?? VMConfig.randomMacAddress()

        let clipboard = (sharing["ClipboardSharing"] as? Bool) ?? false
        let rtcLocal = (qemu["RTCLocalTime"] as? Bool) ?? true
        let screenshotCandidate = "\(bundlePath)/screenshot.png"
        let screenshotPath = fm.fileExists(atPath: screenshotCandidate) ? screenshotCandidate : nil
        let usbTablet = (osFamily != .windows95 && osFamily != .windows98 && osFamily != .windowsME)

        var notes = ""
        if isSuspended {
            notes = Self.suspendedAutoNote
        }

        let utmIcon = info["Icon"] as? String
        let isCustomIcon = (info["IconCustom"] as? Bool) ?? false
        let resolvedIconName: String? = {
            if isCustomIcon, let utmIcon, !utmIcon.isEmpty {
                let candidate = "\(dataDir)/\(utmIcon)"
                if fm.fileExists(atPath: candidate) { return candidate }
            }
            return (utmIcon?.isEmpty == false) ? utmIcon : osFamily.defaultIconName
        }()

        return VMConfig(
            name: vmName,
            notes: notes,
            osFamily: osFamily,
            backend: .standard,
            architecture: arch,
            machine: machine,
            cpuModel: cpuModel,
            cpuCores: cpuCores,
            forceMulticore: forceMulticore,
            useHypervisor: useHypervisor,
            memoryMB: memoryMB,
            jitCacheMB: jitCacheMB,
            display: display,
            vramMB: arch == .i386 ? 32 : 64,
            dynamicResolution: false,
            retinaMode: utmNativeRes,
            diskPath: resolvedDisk,
            diskBus: primaryBus,
            cdromISOPath: cdromISO,
            floppyPath: floppyPath,
            extraDrives: extraDrives,
            audio: audio,
            network: network,
            macAddress: mac,
            usbTablet: usbTablet,
            clipboardSharing: clipboard,
            rtcLocalTime: rtcLocal,
            sourceUtmPath: bundlePath,
            utmSuspendedWarning: isSuspended,
            iconName: resolvedIconName,
            screenshotPath: screenshotPath
        )
    }

    public static let suspendedAutoNote = "Suspended in UTM — shut down in UTM before launching here."

    /// Live-checks a `.utm` bundle's `snapshots.plist` for an active `SuspendIdentifier`.
    /// Returns `false` as soon as the VM is cleanly shut down or stopped inside UTM.
    public static func isBundleSuspended(at bundlePath: String) -> Bool {
        let snapshotsPath = "\(bundlePath)/snapshots.plist"
        guard let snapData = try? Data(contentsOf: URL(fileURLWithPath: snapshotsPath)),
              let snapPlist = try? PropertyListSerialization.propertyList(from: snapData, format: nil) as? [String: Any],
              let suspendId = snapPlist["SuspendIdentifier"] as? String else {
            return false
        }
        return !suspendId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func inferOSFamily(name: String, icon: String?, arch: VMArchitecture) -> VMOSFamily {
        let joined = "\(name) \(icon ?? "")".lowercased()
        if joined.contains("windows 11") || joined.contains("win11") { return .windows11 }
        if joined.contains("windows 10") || joined.contains("win10") { return .windows10 }
        if joined.contains("windows 8") || joined.contains("win8") || joined.contains("8.1") { return .windows8 }
        if joined.contains("vista") { return .windowsVista }
        if joined.contains("windows 7") || joined.contains("win7") { return .windows7 }
        if joined.contains("xp") { return .windowsXP }
        if joined.contains("2000") || joined.contains("win2k") { return .windows2000 }
        if joined.contains("nt 4") || joined.contains("nt4") { return .windowsNT4 }
        if joined.contains("windows me") || joined.contains("winme") { return .windowsME }
        if joined.contains("98") { return .windows98 }
        if joined.contains("95") { return .windows95 }
        if joined.contains("3.1") || joined.contains("311") { return .windows311 }
        if joined.contains("linux") || joined.contains("ubuntu") || joined.contains("alpine") || joined.contains("debian") {
            return .linux
        }
        return arch == .aarch64 ? .linux : .other
    }

    public static func cloneFileAPFS(from src: String, to dst: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/cp")
        proc.arguments = ["-c", src, dst]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            try FileManager.default.copyItem(atPath: src, toPath: dst)
        }
    }

    public static func slug(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(s.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "vm" : cleaned
    }
}
