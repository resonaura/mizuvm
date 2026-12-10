import Foundation

public struct AeroRuntimePaths: Equatable, Sendable {
    public let rootDir: String
    public let qemuX86_64: String
    public let qemuImg: String
    public let libDir: String
    public let shareDir: String
    public let guestToolsISO: String?

    public init(
        rootDir: String,
        qemuX86_64: String,
        qemuImg: String,
        libDir: String,
        shareDir: String,
        guestToolsISO: String?
    ) {
        self.rootDir = rootDir
        self.qemuX86_64 = qemuX86_64
        self.qemuImg = qemuImg
        self.libDir = libDir
        self.shareDir = shareDir
        self.guestToolsISO = guestToolsISO
    }
}

public struct DiscoveredISO: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let sizeBytes: Int64

    public init(name: String, path: String, sizeBytes: Int64) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
    }
}

public struct RuntimeLocator: Sendable {
    public static let shared = RuntimeLocator()

    public init() {}

    public func locateAeroRuntime(customRoot: String? = nil) -> AeroRuntimePaths? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        if let customRoot, !customRoot.isEmpty {
            candidates.append(customRoot)
        }
        candidates.append(contentsOf: [
            "\(home)/Downloads/aero-on-apple-silicon",
            "\(home)/mizuvm/aero-runtime",
            "\(home)/Library/Application Support/mizuVM/aero-on-apple-silicon",
            "/Applications/mizuVM.app/Contents/Resources/aero-on-apple-silicon",
        ])

        for root in candidates {
            let qemu = "\(root)/runtime/bin/qemu-system-x86_64"
            let libDir = "\(root)/runtime/lib"
            guard fm.isExecutableFile(atPath: qemu), fm.fileExists(atPath: libDir) else {
                continue
            }
            let img = "\(root)/runtime/bin/qemu-img"
            let share = "\(root)/runtime/share/qemu"
            let iso = "\(root)/guest-tools.iso"
            return AeroRuntimePaths(
                rootDir: root,
                qemuX86_64: qemu,
                qemuImg: fm.isExecutableFile(atPath: img) ? img : (locateQemuImg() ?? img),
                libDir: libDir,
                shareDir: share,
                guestToolsISO: fm.fileExists(atPath: iso) ? iso : nil
            )
        }
        return nil
    }

    public func locateQemuBinary(for architecture: VMArchitecture, backend: VMBackend, customAeroRoot: String? = nil) -> String? {
        if backend == .aero3d && (architecture == .x86_64 || architecture == .i386) {
            return locateAeroRuntime(customRoot: customAeroRoot)?.qemuX86_64
        }
        let name = architecture.qemuBinaryName
        let prefixes = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        let fm = FileManager.default
        for prefix in prefixes {
            let candidate = "\(prefix)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func locateQemuImg(customAeroRoot: String? = nil) -> String? {
        let fm = FileManager.default
        for candidate in ["/opt/homebrew/bin/qemu-img", "/usr/local/bin/qemu-img"] {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        if let aero = locateAeroRuntime(customRoot: customAeroRoot), fm.isExecutableFile(atPath: aero.qemuImg) {
            return aero.qemuImg
        }
        return nil
    }

    public func discoverISOs() -> [DiscoveredISO] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let dirs = [
            "\(home)/Library/Application Support/mizuVM/drivers",
            "\(home)/Library/Application Support/mizuVM/isos",
            "\(home)/Downloads/aero-on-apple-silicon",
            "\(home)/Downloads/Haus-UTM-CDs",
            "\(home)/Downloads",
        ]
        var seen = Set<String>()
        var results: [DiscoveredISO] = []

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.lowercased().hasSuffix(".iso") {
                let full = "\(dir)/\(item)"
                guard !seen.contains(full) else { continue }
                seen.insert(full)
                let attrs = try? fm.attributesOfItem(atPath: full)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                results.append(DiscoveredISO(name: item, path: full, sizeBytes: size))
            }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func hostMemoryMB() -> Int {
        Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
    }

    public static func hostCoreCount() -> Int {
        ProcessInfo.processInfo.processorCount
    }
}
