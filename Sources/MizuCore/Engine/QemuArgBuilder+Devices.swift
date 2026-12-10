import Foundation

extension QemuArgBuilder {
    func driveArgs(config: VMConfig) -> [String] {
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
            let fmt = Self.diskFormat(for: config.diskPath)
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
            let fmt = Self.diskFormat(for: drive.path)
            let ro = drive.readOnly ? ",readonly=on" : ""
            let discard = (!drive.readOnly && (drive.bus == .ahci || drive.bus == .virtio)) ? ",discard=unmap" : ""
            switch drive.bus {
            case .ide:
                if ideIndex == 2 { ideIndex = 3 } // reserve ide.1 unit 0 (index 2) for cd0
                out.append(contentsOf: ["-drive", "file=\(drive.path),format=\(fmt),if=ide,index=\(ideIndex),cache=writeback,aio=threads\(ro)"])
                ideIndex += 1
            case .ahci:
                out.append(contentsOf: ["-drive", "file=\(drive.path),format=\(fmt),if=none,id=\(id),cache=writeback,aio=threads\(discard)\(ro)"])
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
                    "-drive", "file=\(drive.path),format=\(fmt),if=none,id=\(id),cache=writeback,aio=threads\(discard)\(ro)",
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

    private static func diskFormat(for path: String) -> String {
        let lower = path.lowercased()
        return (lower.hasSuffix(".raw") || lower.hasSuffix(".img")) ? "raw" : "qcow2"
    }

    func preferredUSBBus(for config: VMConfig) -> USBBusKind {
        if config.architecture == .aarch64 {
            return .xhci
        }
        switch config.osFamily {
        case .windows8, .windows10, .windows11, .linux:
            return .xhci
        case .windowsXP, .windowsVista, .windows7:
            return .ehci
        case .windows311, .windows95, .windows98, .windowsME, .windowsNT4, .windows2000, .other:
            return .uhci
        }
    }

    func usbArgs(config: VMConfig, busKind: USBBusKind, needsBusForAudio: Bool) -> [String] {
        let needsUSB = config.architecture == .aarch64 || config.usbTablet || needsBusForAudio
        guard needsUSB else { return [] }

        var out: [String] = []
        switch busKind {
        case .xhci:
            out.append(contentsOf: ["-device", "qemu-xhci,id=xhci"])
            if config.architecture == .aarch64 {
                out.append(contentsOf: ["-device", "usb-kbd,bus=xhci.0"])
            }
            if config.usbTablet {
                out.append(contentsOf: ["-device", "usb-tablet,bus=xhci.0"])
            }
        case .ehci:
            if config.usbTablet {
                out.append(contentsOf: ["-device", "usb-ehci,id=ehci"])
                out.append(contentsOf: ["-device", "usb-tablet,bus=ehci.0"])
            }
            // QEMU USB Audio is strictly 12 Mb/s full-speed and fails speed check on standalone
            // EHCI, so attach a root UHCI bus (`usb-bus.0`) alongside EHCI when USB audio is used.
            if needsBusForAudio {
                out.append("-usb")
            }
        case .uhci:
            out.append("-usb")
            if config.usbTablet {
                out.append(contentsOf: ["-device", "usb-tablet"])
            }
        }
        return out
    }

    func audioArgs(config: VMConfig, usbBusKind: USBBusKind) -> [String] {
        guard config.audio != .none else { return [] }
        // Disable unused CoreAudio input voice (prevents Bluetooth headphones from dropping out of
        // A2DP into HFP/SCO), keep 8×46.4 ms output headroom for TCG/Bluetooth bursts without
        // excessive A/V lag, and use a 5 ms mixer timer so guest DMA FIFOs stay fed under TCG stalls.
        var out = ["-audiodev", "coreaudio,id=snd0,in.voices=0,out.buffer-length=46440,out.buffer-count=8,timer-period=5000"]
        switch config.audio {
        case .none:
            return []
        case .usbAudio:
            let busSuffix: String = {
                switch usbBusKind {
                case .xhci: return ",bus=xhci.0"
                case .ehci: return ",bus=usb-bus.0"
                case .uhci: return ""
                }
            }()
            out.append(contentsOf: ["-device", "usb-audio\(busSuffix),audiodev=snd0,multi=off"])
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

    func networkArgs(config: VMConfig) -> [String] {
        guard config.network != .none else { return ["-nic", "none"] }
        let mac = config.macAddress.isEmpty ? "" : ",mac=\(config.macAddress)"
        return [
            "-netdev", "user,id=net0",
            "-device", "\(config.network.rawValue),netdev=net0\(mac)",
        ]
    }

    func applyAeroEnvironment(
        env: inout [String: String],
        aero: AeroRuntimePaths,
        config: VMConfig,
        logsDir: String,
        pipelineCacheDir: String
    ) {
        let compilerThreads = max(2, min(4, RuntimeLocator.hostCoreCount() / 2))
        env["VMVGA_LIBDIR"] = aero.libDir
        env["DXVK_LOG_PATH"] = logsDir
        env["DXVK_LOG_LEVEL"] = "info"
        env["SDL_RENDER_DRIVER"] = "opengl"

        // Proven Aero / MoltenVK / DXVK stability flags (aero-on-apple-silicon v1.3)
        env["DXVK_ASYNC_PIPELINES"] = "1"
        env["DXVK_ASYNC_WAIT_MS"] = "150"
        env["DXVK_PIPELINE_CACHE_FILE"] = "\(pipelineCacheDir)/\(config.id.uuidString)-pipelines.cache"
        env["DXVK_CONFIG"] = "dxvk.numCompilerThreads = \(compilerThreads)"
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
