import Foundation

public struct QemuLaunchSpec: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]
    public let environment: [String: String]
    public let qmpSocketPath: String
    public let vncSocketPath: String?

    public init(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        qmpSocketPath: String,
        vncSocketPath: String? = nil
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
        self.qmpSocketPath = qmpSocketPath
        self.vncSocketPath = vncSocketPath
    }

    public var shellPreview: String {
        let envPrefix = environment
            .sorted { $0.key < $1.key }
            .filter { $0.key.hasPrefix("VMVGA_") || $0.key.hasPrefix("DXVK_") || $0.key == "SDL_RENDER_DRIVER" }
            .map { "\($0.key)=\(Self.quote($0.value))" }
        let cmd = ([executablePath] + arguments).map(Self.quote)
        return (envPrefix + cmd).joined(separator: " ")
    }

    private static func quote(_ s: String) -> String {
        if s.isEmpty || s.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'\\$,()"))) != nil {
            return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        return s
    }
}

public enum QemuArgBuilderError: Error, LocalizedError, Equatable {
    case binaryNotFound(VMArchitecture, VMBackend)
    case aeroRuntimeMissing
    case diskMissing(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let arch, let backend):
            return "Could not locate QEMU binary for \(arch.rawValue) (\(backend.label)). Install QEMU via Homebrew (`brew install qemu`) or configure the Aero runtime."
        case .aeroRuntimeMissing:
            return "Aero 3D runtime (patched QEMU 9.2.2 + DXVK) was not found. Expected at ~/Downloads/aero-on-apple-silicon/runtime."
        case .diskMissing(let path):
            return "Primary disk image does not exist: \(path)"
        }
    }
}

public struct QemuArgBuilder: Sendable {
    let locator: RuntimeLocator

    enum USBBusKind {
        case xhci
        case ehci
        case uhci
    }

    public init(locator: RuntimeLocator = .shared) {
        self.locator = locator
    }

    public func build(
        config: VMConfig,
        qmpSocketPath: String,
        vncSocketPath: String? = nil,
        logsDir: String,
        pipelineCacheDir: String,
        verifyDiskExists: Bool = true,
        customAeroRoot: String? = nil
    ) throws -> QemuLaunchSpec {
        let fm = FileManager.default
        if verifyDiskExists && !config.diskPath.isEmpty && !fm.fileExists(atPath: config.diskPath) {
            throw QemuArgBuilderError.diskMissing(config.diskPath)
        }

        let isAero = config.backend == .aero3d && (config.architecture == .x86_64 || config.architecture == .i386)
        let aeroRuntime = isAero ? locator.locateAeroRuntime(customRoot: customAeroRoot) : nil
        if isAero && aeroRuntime == nil {
            throw QemuArgBuilderError.aeroRuntimeMissing
        }

        guard let binary = locator.locateQemuBinary(
            for: config.architecture,
            backend: config.backend,
            customAeroRoot: customAeroRoot
        ) else {
            throw QemuArgBuilderError.binaryNotFound(config.architecture, config.backend)
        }

        let useNativeVnc = config.displayMode == .nativeWindow && vncSocketPath != nil
        var args: [String] = []
        var env = ProcessInfo.processInfo.environment

        // Keep spawned QEMU child processes out of the macOS Dock and Cmd+Tab switcher.
        if let noDock = locator.locateNoDockDylib() {
            let existingInsert = env["DYLD_INSERT_LIBRARIES"] ?? ""
            env["DYLD_INSERT_LIBRARIES"] = existingInsert.isEmpty ? noDock : "\(noDock):\(existingInsert)"
            if useNativeVnc {
                env["MIZUVM_QEMU_BACKGROUND"] = "1"
            } else {
                env.removeValue(forKey: "MIZUVM_QEMU_BACKGROUND")
            }
        }

        if let aero = aeroRuntime {
            if fm.fileExists(atPath: aero.shareDir) {
                args.append(contentsOf: ["-L", aero.shareDir])
            }
            // Always append system QEMU share dir so ROMs (efi-pcnet.rom for Win95/NT4)
            // and VNC keymaps (keymaps/en-us) resolve cleanly under Aero QEMU.
            if let extraShare = locator.locateQemuShareDir() {
                args.append(contentsOf: ["-L", extraShare])
            }
            applyAeroEnvironment(
                env: &env,
                aero: aero,
                config: config,
                logsDir: logsDir,
                pipelineCacheDir: pipelineCacheDir
            )
        }

        // Machine & accelerator (HVF on Intel Macs / Apple Silicon, tuned TCG otherwise)
        args.append(contentsOf: machineArgs(config: config, isAero: isAero))
        args.append(contentsOf: accelArgs(config: config))

        // UEFI Firmware (required for ARM64 Windows 10/11 & Linux, optional for x86_64 Win10/11)
        if config.useUEFI, let fw = locator.locateUEFIFirmware(for: config.architecture) {
            args.append(contentsOf: ["-drive", "if=pflash,format=raw,readonly=on,file=\(fw.code)"])
            if let varsTemplate = fw.varsTemplate {
                let nvramDir = URL(fileURLWithPath: logsDir).deletingLastPathComponent().appendingPathComponent("nvram").path
                try? fm.createDirectory(atPath: nvramDir, withIntermediateDirectories: true)
                let vmVars = "\(nvramDir)/\(config.id.uuidString.lowercased())-vars.fd"
                if !fm.fileExists(atPath: vmVars) {
                    try? fm.copyItem(atPath: varsTemplate, toPath: vmVars)
                }
                if fm.fileExists(atPath: vmVars) {
                    args.append(contentsOf: ["-drive", "if=pflash,format=raw,file=\(vmVars)"])
                }
            }
        }

        // CPU & SMP (under Apple HVF always pass `-cpu host` for full native speed)
        let isNativeHvf = config.useHypervisor && config.architecture.canVirtualizeOnCurrentHost
        let cpu = config.cpuModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if isNativeHvf {
            args.append(contentsOf: ["-cpu", "host"])
        } else if !cpu.isEmpty && cpu != "default" {
            args.append(contentsOf: ["-cpu", cpu])
        }

        let cores = max(1, config.cpuCores)
        args.append(contentsOf: ["-smp", "\(cores),sockets=1,cores=\(cores),threads=1"])
        args.append(contentsOf: ["-m", "\(max(16, config.memoryMB))"])

        // Real-time host clock + drift compensation for smooth Windows timers & audio under TCG/HVF
        let clockBase = config.rtcLocalTime ? "localtime" : "utc"
        if config.architecture == .aarch64 {
            args.append(contentsOf: ["-rtc", "base=\(clockBase),clock=host"])
        } else {
            args.append(contentsOf: ["-rtc", "base=\(clockBase),clock=host,driftfix=slew"])
        }

        // Aero requires VMware SMBIOS so vm3dmp.sys / vmdisp9x activates 3D cleanly
        if isAero {
            args.append(contentsOf: [
                "-smbios", "type=1,manufacturer=VMware,product=VMware Virtual Platform"
            ])
        }

        // Display & GPU
        args.append(contentsOf: displayArgs(config: config, isAero: isAero, vncSocketPath: useNativeVnc ? vncSocketPath : nil))

        // Storage (Primary + Extra + CD + Floppy)
        args.append(contentsOf: driveArgs(config: config))

        // Boot order
        let bootOrder = config.bootFromCD ? "dc" : "c"
        if config.architecture != .aarch64 {
            args.append(contentsOf: ["-boot", "order=\(bootOrder),menu=on"])
        }

        // High-efficiency USB controller (xHCI for Win8+/Linux/ARM64, EHCI for XP/Vista/7, UHCI legacy)
        let usbKind = preferredUSBBus(for: config)
        let usbAudioNeedsBus = config.audio == .usbAudio
        args.append(contentsOf: usbArgs(config: config, busKind: usbKind, needsBusForAudio: usbAudioNeedsBus))

        // Audio & Network
        args.append(contentsOf: audioArgs(config: config, usbBusKind: usbKind))
        args.append(contentsOf: networkArgs(config: config))

        // Clipboard (virtio-serial + qemu-vdagent)
        if config.clipboardSharing {
            args.append(contentsOf: [
                "-device", "virtio-serial-pci",
                "-chardev", "qemu-vdagent,id=vdagent,name=vdagent,clipboard=on",
                "-device", "virtserialport,chardev=vdagent,name=com.redhat.spice.0",
            ])
        }

        // QMP Control Socket
        args.append(contentsOf: ["-qmp", "unix:\(qmpSocketPath),server=on,wait=off"])
        args.append(contentsOf: ["-name", config.name])

        // Extra user-specified args
        args.append(contentsOf: Self.splitShellArgs(config.extraQemuArgs))

        return QemuLaunchSpec(
            executablePath: binary,
            arguments: args,
            environment: env,
            qmpSocketPath: qmpSocketPath,
            vncSocketPath: useNativeVnc ? vncSocketPath : nil
        )
    }

    private func machineArgs(config: VMConfig, isAero: Bool) -> [String] {
        if isAero {
            let base = config.machine == .q35 ? "q35" : "pc"
            return ["-M", config.osFamily.isWin9xOrDOS ? "\(base),vmport=on" : "\(base),vmport=on,hpet=on"]
        }
        switch config.machine {
        case .pc:
            return ["-M", "pc"]
        case .q35:
            return ["-M", "q35"]
        case .virt:
            return ["-M", "virt,highmem=on"]
        }
    }

    private func accelArgs(config: VMConfig) -> [String] {
        // Native Apple Hypervisor.framework (HVF) on Apple Silicon (ARM64) AND Intel Macs (x86/x86_64)
        if config.useHypervisor && config.architecture.canVirtualizeOnCurrentHost {
            return ["-accel", "hvf"]
        }
        var parts = ["tcg"]
        if config.forceMulticore && config.cpuCores > 1 {
            parts.append("thread=multi")
        } else {
            // Single-core guests avoid MTTCG atomic memory-barrier overhead
            parts.append("thread=single")
        }
        let tb = config.jitCacheMB > 0 ? config.jitCacheMB : min(1024, max(256, config.memoryMB / 2))
        parts.append("tb-size=\(tb)")
        return ["-accel", parts.joined(separator: ",")]
    }

    private func displayArgs(config: VMConfig, isAero: Bool, vncSocketPath: String?) -> [String] {
        var out: [String] = []
        if let vncSocketPath {
            out.append(contentsOf: ["-display", "none"])
            out.append(contentsOf: ["-vnc", "unix:\(vncSocketPath)"])
        } else if isAero {
            out.append(contentsOf: ["-display", "sdl,window-close=off"])
        } else {
            out.append(contentsOf: ["-display", "cocoa"])
        }

        out.append(contentsOf: ["-vga", "none"])
        if isAero {
            let vram = max(32, config.vramMB)
            let vgpu = max(9, config.vgpuGeneration)
            out.append(contentsOf: ["-device", "vmvga,vgpu=\(vgpu),debug=off,vgamem_mb=\(vram)"])
        } else {
            switch config.display {
            case .vmvga, .vmwareSVGA:
                out.append(contentsOf: ["-device", "vmware-svga,vgamem_mb=\(max(16, config.vramMB))"])
            case .stdVGA:
                out.append(contentsOf: ["-device", "VGA,vgamem_mb=\(max(16, config.vramMB))"])
            case .cirrus:
                out.append(contentsOf: ["-device", "cirrus-vga"])
            case .virtioVGA:
                out.append(contentsOf: ["-device", config.architecture == .aarch64 ? "virtio-gpu-pci" : "virtio-vga"])
            case .ramfb:
                out.append(contentsOf: ["-device", "ramfb"])
            }
        }
        return out
    }
}
