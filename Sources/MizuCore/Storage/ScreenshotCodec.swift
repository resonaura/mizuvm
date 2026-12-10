import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ScreenshotCodecError: Error, LocalizedError {
    case createDestinationFailed(String)
    case finalizeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .createDestinationFailed(let path):
            return "Could not create PNG destination at \(path)"
        case .finalizeFailed(let path):
            return "Failed to finalize PNG image at \(path)"
        }
    }
}

public enum ScreenshotCodec {
    /// Returns `true` when the frame is effectively solid black (e.g. early BIOS boot,
    /// mode switch, or guest power-off) so periodic auto-captures never overwrite a real desktop preview.
    public static func isMostlyBlank(_ image: CGImage) -> Bool {
        let w = 16
        let h = 16
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return false
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var lumaSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i])
            let g = Double(pixels[i + 1])
            let b = Double(pixels[i + 2])
            lumaSum += 0.299 * r + 0.587 * g + 0.114 * b
        }
        let avgLuma = lumaSum / Double(w * h)
        return avgLuma < 5.0
    }

    /// Atomically encodes a `CGImage` to a PNG file without spawning external processes.
    public static func savePNG(_ image: CGImage, to path: String) throws {
        let fm = FileManager.default
        let destURL = URL(fileURLWithPath: path)
        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let tmpPath = "\(path).\(UUID().uuidString.prefix(8)).tmp"
        let tmpURL = URL(fileURLWithPath: tmpPath)
        defer { try? fm.removeItem(at: tmpURL) }

        guard let dest = CGImageDestinationCreateWithURL(
            tmpURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ScreenshotCodecError.createDestinationFailed(path)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ScreenshotCodecError.finalizeFailed(path)
        }

        if fm.fileExists(atPath: path) {
            _ = try fm.replaceItemAt(destURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: destURL)
        }
    }
}
