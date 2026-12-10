import Foundation

public struct VMDiskStats: Equatable, Sendable {
    public let physicalBytes: Int64
    public let virtualBytes: Int64

    public init(physicalBytes: Int64, virtualBytes: Int64) {
        self.physicalBytes = physicalBytes
        self.virtualBytes = virtualBytes
    }
}

public final class VMStore: Sendable {
    public let appSupportDir: String
    public let vmsFilePath: String
    public let disksDir: String
    public let driversDir: String
    public let iconsDir: String
    public let logsDir: String
    public let screenshotsDir: String
    public let pipelineCacheDir: String

    public init(baseDir: String? = nil) {
        let root: String
        if let baseDir {
            root = baseDir
        } else {
            let fm = FileManager.default
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
                ?? "\(fm.homeDirectoryForCurrentUser.path)/Library/Application Support"
            let preferred = "\(appSupport)/MizuVM"
            let legacy = "\(appSupport)/mizuVM"
            if !fm.fileExists(atPath: preferred) && fm.fileExists(atPath: legacy) {
                try? fm.moveItem(atPath: legacy, toPath: preferred)
            }
            root = preferred
        }
        self.appSupportDir = root
        self.vmsFilePath = "\(root)/vms.json"
        self.disksDir = "\(root)/disks"
        self.driversDir = "\(root)/drivers"
        self.iconsDir = "\(root)/icons"
        self.logsDir = "\(root)/logs"
        self.screenshotsDir = "\(root)/screenshots"
        self.pipelineCacheDir = "\(root)/pipelines"

        let fm = FileManager.default
        for dir in [root, disksDir, driversDir, iconsDir, logsDir, screenshotsDir, pipelineCacheDir] {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    public func loadVMs() -> [VMConfig] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: vmsFilePath)) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([VMConfig].self, from: data)) ?? []
    }

    public func saveVMs(_ vms: [VMConfig]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(vms)
        let tmp = "\(vmsFilePath).tmp"
        try data.write(to: URL(fileURLWithPath: tmp), options: .atomic)
        let fm = FileManager.default
        if fm.fileExists(atPath: vmsFilePath) {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: vmsFilePath), withItemAt: URL(fileURLWithPath: tmp))
        } else {
            try fm.moveItem(atPath: tmp, toPath: vmsFilePath)
        }
    }

    public func qmpSocketPath(for vmId: UUID) -> String {
        // macOS sun_path is capped at 104 bytes; keep path short in /tmp
        let shortId = String(vmId.uuidString.prefix(12)).lowercased()
        return "/tmp/mizuvm-\(shortId).sock"
    }

    public func vncSocketPath(for vmId: UUID) -> String {
        let shortId = String(vmId.uuidString.prefix(12)).lowercased()
        return "/tmp/mizuvm-\(shortId).vnc"
    }

    public func recommendedDriverISO(for osFamily: VMOSFamily) -> String? {
        let name: String
        switch osFamily {
        case .windowsVista, .windows7, .windows8, .windows10, .windows11:
            name = "mizu-drivers-vista.iso"
        case .windowsXP, .windows2000, .windowsNT4:
            name = "mizu-drivers-xp.iso"
        case .windows98, .windowsME:
            name = "mizu-drivers-win98-me.iso"
        case .windows95:
            name = "mizu-drivers-win95.iso"
        case .windows311, .linux, .other:
            return nil
        }
        let path = "\(driversDir)/\(name)"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    public func screenshotPath(for vmId: UUID) -> String {
        "\(screenshotsDir)/\(vmId.uuidString.lowercased()).png"
    }

    /// Copies a user-selected custom icon image into `iconsDir` so deleting/moving the original
    /// source file never breaks the VM's icon (matching UTM's embedded custom icon behavior).
    public func importCustomIcon(from sourcePath: String, for vmId: UUID) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(atPath: iconsDir, withIntermediateDirectories: true)
        let ext = URL(fileURLWithPath: sourcePath).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "png" : ext
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = "\(iconsDir)/\(vmId.uuidString.lowercased())-\(stamp).\(safeExt)"
        if fm.fileExists(atPath: dest) {
            try fm.removeItem(atPath: dest)
        }
        try fm.copyItem(atPath: sourcePath, toPath: dest)
        return dest
    }

    public func createQcow2Disk(named name: String, sizeGB: Int, locator: RuntimeLocator = .shared) throws -> String {
        guard let qemuImg = locator.locateQemuImg() else {
            throw NSError(domain: "MizuVM", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "qemu-img was not found. Install QEMU via Homebrew (`brew install qemu`)."
            ])
        }
        let slug = UtmImporter.slug(name)
        var path = "\(disksDir)/\(slug).qcow2"
        if FileManager.default.fileExists(atPath: path) {
            path = "\(disksDir)/\(slug)-\(Int(Date().timeIntervalSince1970)).qcow2"
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: qemuImg)
        proc.arguments = ["create", "-f", "qcow2", path, "\(max(1, sizeGB))G"]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "qemu-img failed"
            throw NSError(domain: "MizuVM", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errText])
        }
        return path
    }

    public func diskStats(at path: String, locator: RuntimeLocator = .shared) -> VMDiskStats? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        let attrs = try? fm.attributesOfItem(atPath: path)
        let phys = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        var virt: Int64 = phys

        if let qemuImg = locator.locateQemuImg() {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: qemuImg)
            proc.arguments = ["info", "--output=json", path]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            if (try? proc.run()) != nil {
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let v = json["virtual-size"] as? Int64 {
                    virt = v
                }
            }
        }
        return VMDiskStats(physicalBytes: phys, virtualBytes: virt)
    }

    public func discoverInitialVMs(locator: RuntimeLocator = .shared) -> [VMConfig] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var found: [VMConfig] = []
        var aeroFamilies = Set<VMOSFamily>()

        // 1. Discover Aero 3D Vista/Win7 disks inside aero-on-apple-silicon/vms/
        let aero = locator.locateAeroRuntime()
        if let aero {
            let vmsDir = "\(aero.rootDir)/vms"
            if let items = try? fm.contentsOfDirectory(atPath: vmsDir) {
                for item in items.sorted() where item.lowercased().hasSuffix(".qcow2") {
                    let diskPath = "\(vmsDir)/\(item)"
                    let lower = item.lowercased()
                    let isWin7 = lower.contains("win7") || lower.contains("windows7")
                    let presetId = isWin7 ? "win7-aero" : "vista-aero"
                    if let preset = VMPreset.all.first(where: { $0.id == presetId }) {
                        let name = isWin7 ? "Windows 7" : "Windows Vista"
                        let bestISO = recommendedDriverISO(for: preset.osFamily) ?? aero.guestToolsISO
                        var cfg = preset.makeConfig(name, diskPath, bestISO)
                        let utmVistaShot = "\(home)/Downloads/Windows Vista.utm/screenshot.png"
                        if !isWin7 && fm.fileExists(atPath: utmVistaShot) {
                            cfg.screenshotPath = utmVistaShot
                        }
                        aeroFamilies.insert(cfg.osFamily)
                        found.append(cfg)
                    }
                }
            }
        }

        // 2. Discover existing .utm bundles in ~/Downloads (skip OS families already covered by Aero 3D)
        let downloads = "\(home)/Downloads"
        let importer = UtmImporter()
        if let items = try? fm.contentsOfDirectory(atPath: downloads) {
            for item in items.sorted() where item.lowercased().hasSuffix(".utm") {
                let bundle = "\(downloads)/\(item)"
                if var cfg = try? importer.importBundle(at: bundle) {
                    if aeroFamilies.contains(cfg.osFamily) {
                        continue
                    }
                    if let driverISO = recommendedDriverISO(for: cfg.osFamily) {
                        cfg.cdromISOPath = driverISO
                    }
                    let aeroEligible: Set<VMOSFamily> = [
                        .windows95, .windows98, .windowsME, .windowsNT4, .windows2000,
                        .windowsXP, .windowsVista, .windows7, .windows8, .windows10, .windows11,
                    ]
                    if aero != nil && cfg.architecture != .aarch64 && aeroEligible.contains(cfg.osFamily) {
                        cfg.backend = .aero3d
                        cfg.display = .vmvga
                        cfg.vgpuGeneration = max(9, cfg.vgpuGeneration)
                        cfg.vramMB = cfg.osFamily.isWin9xOrDOS ? 64 : (cfg.osFamily == .windowsXP ? 128 : 256)
                        cfg.dynamicResolution = !cfg.osFamily.isWin9xOrDOS && cfg.osFamily != .windows2000 && cfg.osFamily != .windowsNT4
                    }
                    found.append(cfg)
                }
            }
        }
        return found
    }

    public static func convertPPMToPNG(ppmPath: String, pngPath: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        proc.arguments = ["-s", "format", "png", ppmPath, "--out", pngPath]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        try? FileManager.default.removeItem(atPath: ppmPath)
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "MizuVM", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Failed converting QEMU screenshot PPM to PNG"
            ])
        }
    }
}
