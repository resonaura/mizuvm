import AppKit
import MizuCore
import SwiftUI

@MainActor
final class OSIconStore {
    static let shared = OSIconStore()

    private var cache: [String: NSImage] = [:]
    private let iconsDir: String?
    let availableIconNames: [String]

    nonisolated static let supportedCustomExtensions = ["png", "icns", "jpg", "jpeg", "tiff", "heic", "webp"]

    static let featuredIconNames: [String] = [
        "Windows7",
        "windows-xp",
        "windows-9x",
        "windows",
        "windows-11",
        "msdos",
        "macos",
        "linux",
        "ubuntu",
        "debian",
        "arch-linux",
        "fedora",
        "alpine",
        "nixos",
        "freebsd",
        "haiku-os",
        "amigaos",
        "os2",
        "android",
        "chrome-os",
    ]

    private init() {
        let fm = FileManager.default
        let candidates: [String?] = [
            Bundle.main.resourcePath.map { "\($0)/OSIcons" },
            Bundle.module.resourcePath.map { "\($0)/OSIcons" },
            Bundle.main.resourcePath.map { "\($0)/mizuvm_MizuApp.bundle/OSIcons" },
        ]
        var foundDir: String?
        for c in candidates {
            if let dir = c, fm.fileExists(atPath: dir) {
                foundDir = dir
                break
            }
        }
        self.iconsDir = foundDir

        if let dir = foundDir, let items = try? fm.contentsOfDirectory(atPath: dir) {
            self.availableIconNames = items
                .filter { $0.lowercased().hasSuffix(".png") }
                .map { String($0.dropLast(4)) }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        } else {
            self.availableIconNames = []
        }
    }

    func invalidate(_ key: String) {
        cache.removeValue(forKey: key)
    }

    func image(named name: String) -> NSImage? {
        if let cached = cache[name] {
            return cached
        }
        if name.contains("/"), let img = NSImage(contentsOfFile: name) {
            cache[name] = img
            return img
        }
        if let dir = iconsDir {
            let direct = "\(dir)/\(name).png"
            if let img = NSImage(contentsOfFile: direct) {
                cache[name] = img
                return img
            }
            if let match = availableIconNames.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                let path = "\(dir)/\(match).png"
                if let img = NSImage(contentsOfFile: path) {
                    cache[name] = img
                    return img
                }
            }
        }
        return nil
    }
}

struct OSIconView: View {
    let iconName: String
    let fallbackSymbol: String
    var size: CGFloat = 34
    var showGlassBackdrop: Bool = true

    private var isCustomFile: Bool {
        iconName.contains("/")
    }

    var body: some View {
        ZStack {
            if showGlassBackdrop {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(nsColor: .quaternarySystemFill))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                    )
                    .frame(width: size, height: size)
            }

            if let nsImg = OSIconStore.shared.image(named: iconName) {
                let innerSize = showGlassBackdrop ? size * 0.76 : size
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: isCustomFile ? .fill : .fit)
                    .frame(width: innerSize, height: innerSize)
                    .clipShape(RoundedRectangle(cornerRadius: isCustomFile ? innerSize * 0.22 : 0, style: .continuous))
                    .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}
