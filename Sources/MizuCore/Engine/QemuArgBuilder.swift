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
    private let locator: RuntimeLocator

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

        // Machine & accelerator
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

        // CPU & SMP
        let isNativeHvf = config.useHypervisor && config.architecture.canVirtualizeOnCurrentHost
        let cpu = config.cpuModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cpu.isEmpty && cpu != "default" {
            args.append(contentsOf: ["-cpu", cpu])
        } else if isNativeHvf {
            args.append(contentsOf: ["-cpu", "host"])
        }

        let cores = max(1, config.cpuCores)
        args.append(contentsOf: ["-smp", "\(cores),sockets=1,cores=\(cores),threads=1"])
        args.append(contentsOf: ["-m", "\(max(16, config.memoryMB))"])

        if config.rtcLocalTime {
            args.append(contentsOf: ["-rtc", "base=localtime"])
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

        // Input
        if config.architecture == .aarch64 {
            args.append(contentsOf: ["-device", "qemu-xhci", "-device", "usb-kbd"])
            if config.usbTablet {
                args.append(contentsOf: ["-device", "usb-tablet"])
            }
        } else if config.usbTablet {
            args.append(contentsOf: ["-usb", "-device", "usb-tablet"])
        }

        // Audio
        args.append(contentsOf: audioArgs(config: config, isAero: isAero))

        // Network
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
        let extra = Self.splitShellArgs(config.extraQemuArgs)
        args.append(contentsOf: extra)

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

    private func driveArgs(config: VMConfig) -> [String] {
        var out: [String] = []
        var ahciAdded = false

        func ensureAHCI() {
            if !ahciAdded {
                out.append(contentsOf: ["-device", "ahci,id=ahci0"])
                ahciAdded = true
            }
        }

        // Q35 already provides a built-in ICH9 AHCI controller on buses ide.0..ide.5; adding a
        // second PCI AHCI controller triggers redundant Windows bus enumeration/timeouts.
        let useBuiltInQ35AHCI = (config.machine == .q35)

        // Primary disk (writeback + threaded AIO for 3-5x faster guest disk I/O)
        if !config.diskPath.isEmpty {
            let fmt = config.diskPath.lowercased().hasSuffix(".raw") || config.diskPath.lowercased().hasSuffix(".img") ? "raw" : "qcow2"
            switch config.diskBus {
            case .ide:
                out.append(contentsOf: ["-drive", "file=\(config.diskPath),format=\(fmt),if=ide,index=0,cache=writeback,aio=threads"])
            case .ahci:
                out.append(contentsOf: ["-drive", "file=\(config.diskPath),format=\(fmt),if=none,id=hd0,cache=writeback,aio=threads,discard=unmap"])
                if useBuiltInQ35AHCI {
                    out.append(contentsOf: ["-device", "ide-hd,drive=hd0,bus=ide.0,bootindex=0"])
                } else {
                    ensureAHCI()
                    out.append(contentsOf: ["-device", "ide-hd,drive=hd0,bus=ahci0.0,bootindex=0"])
                }
            case .virtio:
                out.append(contentsOf: [
                    "-drive", "file=\(config.diskPath),format=\(fmt),if=none,id=hd0,cache=writeback,aio=threads,discard=unmap",
                    "-device", "virtio-blk-pci,drive=hd0,bootindex=0",
                ])
            }
        }

        // Extra disks
        var ideIndex = 1
        var ahciPort = 1
        var q35SataPort = 2 // ide.0 = primary disk, ide.1 = cd0
        for (idx, drive) in config.extraDrives.enumerated() where !drive.path.isEmpty {
            let id = "extra\(idx)"
            let fmt = drive.path.lowercased().hasSuffix(".raw") || drive.path.lowercased().hasSuffix(".img") ? "raw" : "qcow2"
            let ro = drive.readOnly ? ",readonly=on" : ""
            switch drive.bus {
            case .ide:
                if ideIndex == 2 { ideIndex = 3 } // reserve ide.1 unit 0 (index 2) for cd0
                out.append(contentsOf: ["-drive", "file=\(drive.path),format=\(fmt),if=ide,index=\(ideIndex)\(ro)"])
                ideIndex += 1
            case .ahci:
                out.append(contentsOf: ["-drive", "file=\(drive.path),format=\(fmt),if=none,id=\(id)\(ro)"])
                if useBuiltInQ35AHCI {
                    out.append(contentsOf: ["-device", "ide-hd,drive=\(id),bus=ide.\(q35SataPort)"])
                    q35SataPort += 1
                } else {
                    ensureAHCI()
                    out.append(contentsOf: ["-device", "ide-hd,drive=\(id),bus=ahci0.\(ahciPort)"])
                    ahciPort += 1
                }
            case .virtio:
                out.append(contentsOf: [
                    "-drive", "file=\(drive.path),format=\(fmt),if=none,id=\(id)\(ro)",
                    "-device", "virtio-blk-pci,drive=\(id)",
                ])
            }
        }

        // Always attach one hot-swappable CD-ROM drive (id=cd0, device id=cdrom)
        if let iso = config.cdromISOPath, !iso.isEmpty {
            out.append(contentsOf: ["-drive", "if=none,id=cd0,media=cdrom,readonly=on,aio=threads,file=\(iso)"])
        } else {
            out.append(contentsOf: ["-drive", "if=none,id=cd0,media=cdrom,readonly=on"])
        }
        if config.architecture == .aarch64 {
            out.append(contentsOf: ["-device", "virtio-scsi-pci,id=scsi0", "-device", "scsi-cd,drive=cd0,id=cdrom,bus=scsi0.0"])
        } else if config.diskBus == .ahci {
            if useBuiltInQ35AHCI {
                out.append(contentsOf: ["-device", "ide-cd,drive=cd0,id=cdrom,bus=ide.1"])
            } else {
                ensureAHCI()
                out.append(contentsOf: ["-device", "ide-cd,drive=cd0,id=cdrom,bus=ahci0.\(ahciPort)"])
            }
        } else {
            out.append(contentsOf: ["-device", "ide-cd,drive=cd0,id=cdrom,bus=ide.1,unit=0"])
        }

        // Optional floppy
        if let floppy = config.floppyPath, !floppy.isEmpty {
            out.append(contentsOf: ["-drive", "file=\(floppy),if=floppy,index=0"])
        }

        return out
    }

    private func audioArgs(config: VMConfig, isAero: Bool) -> [String] {
        guard config.audio != .none else { return [] }
        // Disable unused CoreAudio input voice (prevents Bluetooth headphones from dropping out of
        // A2DP into HFP/SCO), keep 8×46.4 ms output headroom for TCG/Bluetooth bursts without
        // excessive A/V lag, and use a 5 ms mixer timer so guest DMA FIFOs stay fed under TCG stalls.
        var out = ["-audiodev", "coreaudio,id=snd0,in.voices=0,out.buffer-length=46440,out.buffer-count=8,timer-period=5000"]
        switch config.audio {
        case .none:
            return []
        case .usbAudio:
            if !config.usbTablet { out.append("-usb") }
            out.append(contentsOf: ["-device", "usb-audio,audiodev=snd0,multi=off"])
        case .intelHDA:
            out.append(contentsOf: [
                "-device", "intel-hda,msi=auto",
                "-device", "hda-output,audiodev=snd0,use-timer=on",
            ])
        case .ac97:
            out.append(contentsOf: ["-device", "AC97,audiodev=snd0"])
        case .es1370:
            out.append(contentsOf: ["-device", "ES1370,audiodev=snd0"])
        case .sb16:
            out.append(contentsOf: ["-device", "sb16,audiodev=snd0"])
        }
        return out
    }

    private func networkArgs(config: VMConfig) -> [String] {
        guard config.network != .none else { return ["-nic", "none"] }
        let mac = config.macAddress.isEmpty ? "" : ",mac=\(config.macAddress)"
        return [
            "-netdev", "user,id=net0",
            "-device", "\(config.network.rawValue),netdev=net0\(mac)",
        ]
    }

    private func applyAeroEnvironment(
        env: inout [String: String],
        aero: AeroRuntimePaths,
        config: VMConfig,
        logsDir: String,
        pipelineCacheDir: String
    ) {
        env["VMVGA_LIBDIR"] = aero.libDir
        env["DXVK_LOG_PATH"] = logsDir
        env["DXVK_LOG_LEVEL"] = "info"
        env["SDL_RENDER_DRIVER"] = "opengl"

        // Proven Aero / MoltenVK / DXVK stability flags (aero-on-apple-silicon v1.3)
        env["DXVK_ASYNC_PIPELINES"] = "1"
        env["DXVK_ASYNC_WAIT_MS"] = "150"
        env["DXVK_PIPELINE_CACHE_FILE"] = "\(pipelineCacheDir)/\(config.id.uuidString)-pipelines.cache"
        env["DXVK_CONFIG"] = "dxvk.numCompilerThreads = 3"
        env["DXVK_CHUNK_FREE_GRACE"] = "1"
        env["DXVK_MVK_COMPLETION_FENCE"] = "1"
        env["DXVK_MVK_STATIC_VERTEX_STRIDES"] = "1"
        env["DXVK_HOLD_EMPTY_CHUNKS"] = "1"
        env["DXVK_MVK_WAIT_IDLE_ON_RESOURCE_DESTROY"] = "0"
        env["DXVK_FORCE_DEPTH_LOAD"] = "1"
        env["DXVK_FORCE_COLOR_LOAD"] = "1"
        env["DXVK_NO_COLOR_STORE_DISCARD"] = "1"
        env["DXVK_FORCE_FULL_RENDER_AREA"] = "0"

        env["VMVGA_SHADER_CACHE"] = "1"
        env["VMVGA_ARTIFACT_FULL_REPLAY"] = "1"
        env["VMVGA_REPLAY_NORESET"] = "1"
        env["VMVGA_X8_AS_A8"] = "1"
        env["VMVGA_DMA_PARTIAL_UPLOAD"] = "1"
        env["VMVGA_PRESERVE_ON_RECREATE"] = "1"
        env["VMVGA_CLEAR_PRESERVE"] = "1"
        env["VMVGA_D3D9_EXTRA_CAPS"] = "1"
        env["VMVGA_DYNAMIC_RES"] = config.dynamicResolution ? "1" : "0"
    }

    public static func splitShellArgs(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escape = false

        for ch in input {
            if escape {
                current.append(ch)
                escape = false
                continue
            }
            if ch == "\\" && !inSingle {
                escape = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }
            if ch.isWhitespace && !inSingle && !inDouble {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
