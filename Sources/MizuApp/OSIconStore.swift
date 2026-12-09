import AppKit
import MizuCore
import SwiftUI

@MainActor
final class OSIconStore {
    static let shared = OSIconStore()

    private var cache: [String: NSImage] = [:]
    private let iconsDir: String?
    let availableIconNames: [String]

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

    func image(named name: String) -> NSImage? {
        if let cached = cache[name] {
            return cached
        }
        // Custom file path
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
            // Case-insensitive match (e.g. windows7 vs Windows7)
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
    let accent: Color
    var size: CGFloat = 34
    var showGlassBackdrop: Bool = true

    var body: some View {
        ZStack {
            if showGlassBackdrop {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                    )
                    .frame(width: size, height: size)
            }

            if let nsImg = OSIconStore.shared.image(named: iconName) {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: showGlassBackdrop ? size * 0.74 : size, height: showGlassBackdrop ? size * 0.74 : size)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
    }
}
